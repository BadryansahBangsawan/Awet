import Foundation
import Observation
import AwetCore

@MainActor
@Observable
public final class LiveAppsService: AppsService {
    public var apps: Loadable<[AppInfo]> = .idle
    public var orphans: Loadable<[OrphanGroup]> = .idle
    public var updates: Loadable<[AppUpdate]> = .idle
    public var requestedUninstall: URL?

    @ObservationIgnored private let env: AppEnvironment
    @ObservationIgnored private var evidenceCache: [String: AppEvidence] = [:]
    @ObservationIgnored private var summaryCache: [String: [InstalledAppSummary]] = [:]
    @ObservationIgnored private var updateOffers: [String: AppUpdateOffer] = [:]
    @ObservationIgnored private var lastOrphanSummaries: [InstalledAppSummary] = []

    public init() {
        self.env = .live()
    }

    init(environment: AppEnvironment) {
        self.env = environment
    }

    // MARK: - Apps

    public func loadApps() async {
        apps = .loading(progress: nil)
        let environment = env
        let list = await Task.detached(priority: .userInitiated) {
            LiveAppsService.scanApplications(in: environment)
        }.value
        apps = .ready(list)
    }

    public func measure(_ app: AppInfo) async {
        let (evidence, others) = await planInputs(for: app)
        let environment = env
        let leftovers = await Task.detached(priority: .userInitiated) {
            let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others)
            return AppLeftoverScanner(env: environment).scan(context: context)
        }.value
        let proven = leftovers.filter(\.tickedByDefault)
        let appBytes = PrivateSize.total(of: app.url)
        let cacheBytes = proven.filter { $0.kind == .cache }.reduce(Int64(0)) { $0.saturatedSum($1.bytes) }
        let dataBytes = proven.filter {
            switch $0.kind {
            case .settings, .login, .background: return true
            default: return false
            }
        }.reduce(Int64(0)) { $0.saturatedSum($1.bytes) }
        let opensAtLogin = !evidence.launchJobs.filter { $0.domain == .userAgent }.isEmpty
        updateApp(app.id) { current in
            var copy = current
            copy.appBytes = appBytes
            copy.cacheBytes = cacheBytes
            copy.dataBytes = dataBytes
            copy.opensAtLogin = opensAtLogin
            return copy
        }
    }

    public func plan(for app: AppInfo) async -> AwetCore.UninstallPlan {
        let (evidence, others) = await planInputs(for: app)
        let environment = env
        let leftovers = await Task.detached(priority: .userInitiated) {
            let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others)
            return AppLeftoverScanner(env: environment).scan(context: context)
        }.value
        return AwetCore.UninstallPlan(app: app, leftovers: leftovers)
    }

    public func uninstall(_ plan: AwetCore.UninstallPlan, only ids: Set<String>) async -> AwetCore.UninstallResult {
        let evidence: AppEvidence
        let others: [InstalledAppSummary]
        if let cached = evidenceCache[plan.app.id], let cachedOthers = summaryCache[plan.app.id] {
            evidence = cached
            others = cachedOthers
        } else {
            (evidence, others) = await planInputs(for: plan.app)
        }
        let outcome = await AppUninstaller(env: env).uninstall(
            plan: plan,
            only: ids,
            evidence: evidence,
            otherSummaries: others
        )
        // Refresh the visible app list: a trashed bundle is no longer
        // installed, and a failed removal keeps it.
        if case .ready(var list) = apps {
            let appStillThere = FileManager.default.fileExists(atPath: plan.app.url.path)
            if !appStillThere {
                list.removeAll { $0.url.path == plan.app.url.path }
                apps = .ready(list)
            }
        }
        return outcome
    }

    public func putBack(_ result: AwetCore.UninstallResult) async -> Bool {
        await AppRestorer(env: env).putBack(result)
    }

    public func clearCache(of app: AppInfo) async -> CleanResult {
        let (evidence, others) = await planInputs(for: app)
        let environment = env
        let leftovers = await Task.detached(priority: .userInitiated) {
            let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others)
            return AppLeftoverScanner(env: environment).scan(context: context)
        }.value
        let cacheLeftovers = leftovers.filter { $0.kind == .cache && $0.tickedByDefault }

        var result = CleanResult()
        var adminMoves: [AdminMove] = []
        var adminBytes: [String: Int64] = [:]
        var seenAdmin: Set<String> = []

        for leftover in cacheLeftovers {
            for url in leftover.paths {
                if let refusal = PathGuard.refusal(for: url, env: env, app: app) {
                    result.failures.append(CleanResult.Failure(path: url.path, reason: refusal))
                    continue
                }
                if env.requiresAdmin(url) {
                    guard let destination = TrashLocation.destination(for: url, env: env) else {
                        result.failures.append(CleanResult.Failure(
                            path: url.path,
                            reason: t("Gagal memindahkan ke Tempat Sampah.")
                        ))
                        continue
                    }
                    if seenAdmin.insert(url.standardizedFileURL.path).inserted {
                        adminMoves.append(AdminMove(source: url, destination: destination))
                        adminBytes[url.standardizedFileURL.path] = leftover.bytes
                    }
                    continue
                }
                do {
                    if let destination = try env.trash(url) {
                        result.trashed[url] = destination
                    }
                    result.trashedBytes = result.trashedBytes.saturatedSum(leftover.bytes)
                } catch {
                    result.failures.append(CleanResult.Failure(
                        path: url.path,
                        reason: t("Gagal memindahkan ke Tempat Sampah.")
                    ))
                }
            }
        }

        if !adminMoves.isEmpty {
            let outcome = await AdminTrashExecutor(env: env).run(moves: adminMoves, receiptIDs: [])
            for move in adminMoves {
                if let destination = outcome.trashed[move.source] {
                    result.trashed[move.source] = destination
                    result.trashedBytes = result.trashedBytes.saturatedSum(
                        adminBytes[move.source.standardizedFileURL.path] ?? 0
                    )
                }
            }
            result.failures.append(contentsOf: outcome.failures)
        }

        if result.failures.isEmpty {
            updateApp(app.id) { current in
                var copy = current
                copy.cacheBytes = 0
                return copy
            }
        }
        return result
    }

    public func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> Bool {
        let inventory = await planInputs(for: app)
        let evidence = inventory.0
        let jobs = evidence.launchJobs.filter { $0.domain == .userAgent }
        guard !jobs.isEmpty else { return false }
        var allGood = true
        for job in jobs {
            if on {
                let result = env.runner.run(
                    executable: env.runtimeTools.launchctl,
                    arguments: ["bootstrap", "gui/\(env.uid)", job.plistURL.path],
                    timeout: 20
                )
                if !result.succeeded { allGood = false }
            } else {
                let target = LaunchJobStopper.userTarget(label: job.label, env: env)
                if case .failed = LaunchJobStopper.stopIfLoaded(target: target, env: env) {
                    allGood = false
                }
            }
        }
        if allGood {
            updateApp(app.id) { current in
                var copy = current
                copy.opensAtLogin = on
                return copy
            }
        }
        return allGood
    }

    // MARK: - Orphans

    public func scanOrphans() async {
        if apps.value == nil {
            await loadApps()
        }
        orphans = .loading(progress: nil)
        let allApps = apps.value ?? []
        let environment = env
        let result = await Task.detached(priority: .userInitiated) { () -> ([OrphanGroup], [InstalledAppSummary]) in
            let summaries = InstalledAppSummaryBuilder.summaries(for: allApps)
            let scanner = OrphanScanner(env: environment)
            let groups = await scanner.scan(installedSummaries: summaries)
            return (groups, summaries)
        }.value
        lastOrphanSummaries = result.1
        orphans = .ready(result.0)
    }

    public func remove(_ groups: [OrphanGroup]) async -> CleanResult {
        let summaries: [InstalledAppSummary]
        if lastOrphanSummaries.isEmpty {
            let allApps = apps.value ?? []
            summaries = InstalledAppSummaryBuilder.summaries(for: allApps)
        } else {
            summaries = lastOrphanSummaries
        }
        let result = await OrphanCleaner(env: env).remove(groups, installedSummaries: summaries)
        if case .ready(var current) = orphans {
            let removedIDs = Set(result.trashed.keys.map { $0.standardizedFileURL.path })
            current = current.compactMap { group in
                let left = group.leftovers.filter { leftover in
                    leftover.paths.contains { !removedIDs.contains($0.standardizedFileURL.path) }
                }
                guard !left.isEmpty else { return nil }
                return OrphanGroup(
                    id: group.id,
                    name: group.name,
                    bundleID: group.bundleID,
                    leftovers: left,
                    suggested: group.suggested
                )
            }
            orphans = .ready(current)
        }
        return result
    }

    // MARK: - Updates

    public func checkUpdates() async {
        if apps.value == nil {
            await loadApps()
        }
        updates = .loading(progress: nil)
        let list = apps.value ?? []
        let environment = env
        let offers = await Task.detached(priority: .utility) { () -> [AppUpdateOffer] in
            var found: [AppUpdateOffer] = []
            let checker = UpdateChecker(env: environment)
            for app in list {
                if let offer = await checker.check(app: app) {
                    found.append(offer)
                }
            }
            return found
        }.value
        var byID: [String: AppUpdateOffer] = [:]
        for offer in offers { byID[offer.appID] = offer }
        updateOffers = byID
        let updatesList = offers.map {
            AppUpdate(app: $0.app, newVersion: $0.newVersion, fromAppStore: $0.fromAppStore, state: .available)
        }
        .sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
        updates = .ready(updatesList)
    }

    public func update(_ ids: [String]) async {
        for id in ids {
            guard let offer = updateOffers[id] else {
                setUpdateState(id, .failed(t("Versi update belum dicek.")))
                continue
            }
            if offer.fromAppStore {
                setUpdateState(id, .failed(t("Perbarui aplikasi ini lewat App Store.")))
                continue
            }
            setUpdateState(id, .downloading(0.1))
            setUpdateState(id, .installing)
            let outcome = await UpdateInstaller(env: env).install(app: offer.app, offer: offer)
            switch outcome {
            case .success:
                setUpdateState(id, .done)
                updateApp(offer.appID) { current in
                    var copy = current
                    copy.version = offer.newVersion
                    return copy
                }
            case .failure(let error):
                setUpdateState(id, .failed(error.localizedDescription))
            }
        }
    }

    public func openAppStore() {
        guard let url = URL(string: "macappstore://showUpdatesPage") else { return }
        env.openURL(url)
    }

    // MARK: - Helpers

    private func setUpdateState(_ id: String, _ state: AppUpdate.State) {
        guard case .ready(var list) = updates,
              let index = list.firstIndex(where: { $0.id == id })
        else {
            // The update state is also useful before checkUpdates finished;
            // keep a ready row only when one exists.
            return
        }
        list[index].state = state
        updates = .ready(list)
    }

    private func updateApp(_ id: String, _ transform: (AppInfo) -> AppInfo) {
        guard case .ready(var list) = apps,
              let index = list.firstIndex(where: { $0.id == id })
        else { return }
        list[index] = transform(list[index])
        apps = .ready(list)
    }

    private func planInputs(for app: AppInfo) async -> (AppEvidence, [InstalledAppSummary]) {
        if let cached = evidenceCache[app.id], let summaries = summaryCache[app.id] {
            return (cached, summaries)
        }
        if apps.value == nil {
            await loadApps()
        }
        let allApps = apps.value ?? []
        let environment = env
        let result = await Task.detached(priority: .userInitiated) { () -> (AppEvidence, [InstalledAppSummary]) in
            let collector = BundleEvidenceCollector(env: environment)
            let evidence = collector.collect(app: app)
            var summaries = InstalledAppSummaryBuilder.summaries(for: allApps)
                .filter { $0.url.standardizedFileURL.path != app.url.standardizedFileURL.path }
            summaries = InstalledAppSummaryBuilder.withSharedAppGroups(summaries, target: evidence, env: environment)
            return (evidence, summaries)
        }.value
        evidenceCache[app.id] = result.0
        summaryCache[app.id] = result.1
        return result
    }

    nonisolated static func scanApplications(in env: AppEnvironment) -> [AppInfo] {
        let fileManager = FileManager.default
        var seenPaths: Set<String> = []
        var result: [AppInfo] = []
        for root in env.applications {
            let rootPath = root.standardizedFileURL.path
            guard !rootPath.hasPrefix("/System") else { continue }
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                if Task.isCancelled { break }
                if url.pathExtension.lowercased() == "app" {
                    enumerator.skipDescendants()
                    let appURL = url.standardizedFileURL
                    guard !appURL.path.hasPrefix("/System/"), seenPaths.insert(appURL.path).inserted else { continue }
                    guard let meta = BundleMetadataReader.read(at: appURL) else { continue }
                    let bundleID = meta.bundleID
                    result.append(AppInfo(
                        url: appURL,
                        bundleID: bundleID,
                        name: meta.displayName,
                        version: meta.version,
                        isProtected: bundleID.lowercased().hasPrefix("com.apple.")
                    ))
                } else if enumerator.level >= 4 {
                    enumerator.skipDescendants()
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
