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
    /// What was read from an app's bundle, kept for a second try after the bundle itself is gone.
    @ObservationIgnored private var evidenceCache: [String: AppEvidence] = [:]
    @ObservationIgnored private var updateOffers: [String: AppUpdateOffer] = [:]
    /// Items that went with the password, by their path in the Trash, so that exactly those can come back.
    @ObservationIgnored private var adminItems: [String: FileIdentity] = [:]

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
        let (evidence, others) = await planInputs(for: app, among: apps.value)
        let environment = env
        let measured = await Task.detached(priority: .userInitiated) { () -> (app: Int64, proven: [Leftover], opensAtLogin: Bool) in
            let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others)
            let proven = AppLeftoverScanner(env: environment).scan(context: context).filter(\.tickedByDefault)
            return (PrivateSize.total(of: app.url), proven, LoginAgents(env: environment, evidence: evidence).areOn)
        }.value
        func sum(_ kinds: Set<LeftoverKind>) -> Int64 {
            measured.proven.filter { kinds.contains($0.kind) }.reduce(0) { $0.saturatedSum($1.bytes) }
        }
        updateApp(app.id) { current in
            var copy = current
            copy.appBytes = measured.app
            copy.cacheBytes = sum([.cache])
            copy.dataBytes = sum([.settings, .login, .background])
            copy.opensAtLogin = measured.opensAtLogin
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
        let (evidence, others) = await planInputs(for: plan.app)
        let environment = env
        let outcome = await Task.detached(priority: .userInitiated) {
            await AppUninstaller(env: environment).uninstall(plan: plan, only: ids, evidence: evidence, otherSummaries: others)
        }.value
        adminItems.merge(outcome.identities) { _, new in new }
        // A trashed app is no longer installed, and a failed removal keeps it.
        if case .ready(let list) = apps, FileIdentity(path: plan.app.url.path) == nil {
            apps = .ready(list.filter { $0.url.path != plan.app.url.path })
        }
        return outcome.result
    }

    public func putBack(_ result: AwetCore.UninstallResult) async -> CleanResult {
        let environment = env, identities = adminItems
        return await Task.detached(priority: .userInitiated) {
            await AppRestorer(env: environment).putBack(result, identities: identities)
        }.value
    }

    public func clearCache(of app: AppInfo) async -> CleanResult {
        let (evidence, others) = await planInputs(for: app)
        let environment = env
        let result = await Task.detached(priority: .userInitiated) { () -> CleanResult in
            var removal = Removal(env: environment)
            if environment.isRunning(app.bundleID, app.url) {
                removal.fail(app.url.path, t("App-nya masih kebuka. Tutup dulu, terus coba lagi."))
                return CleanResult(failures: removal.failures)
            }
            let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others)
            let caches = AppLeftoverScanner(env: environment).scan(context: context).filter { $0.kind == .cache && $0.tickedByDefault }
            for url in caches.flatMap(\.paths) { removal.add(url, app: app) }
            if await removal.runAdmin() != nil { removal.runOwn() }
            return CleanResult(
                trashedBytes: caches.filter { $0.paths.allSatisfy(removal.moved) }.reduce(0) { $0.saturatedSum($1.bytes) },
                failures: removal.failures, trashed: removal.trashed)
        }.value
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
        let evidence = await planInputs(for: app, among: apps.value).0
        let environment = env
        let changed = await Task.detached(priority: .userInitiated) {
            LoginAgents(env: environment, evidence: evidence).set(on)
        }.value
        if changed {
            updateApp(app.id) { current in
                var copy = current
                copy.opensAtLogin = on
                return copy
            }
        }
        return changed
    }

    // MARK: - Orphans

    public func scanOrphans() async {
        if apps.value?.isEmpty != false {
            await loadApps()
        }
        orphans = .loading(progress: nil)
        let allApps = apps.value ?? []
        let environment = env
        guard !allApps.isEmpty, environment.appFoldersAreReadable else {
            orphans = .failed(t("Daftar app nggak kebaca, jadi nggak bisa dipastiin mana yang sisa"))
            return
        }
        orphans = .ready(await Task.detached(priority: .userInitiated) {
            OrphanScanner(env: environment).scan(installedSummaries: InstalledAppSummaryBuilder.summaries(for: allApps))
        }.value)
    }

    public func remove(_ groups: [OrphanGroup]) async -> CleanResult {
        let environment = env
        let result = await Task.detached(priority: .userInitiated) {
            // Read again: an app may have been installed since the scan.
            let installed = InstalledAppSummaryBuilder.summaries(for: LiveAppsService.scanApplications(in: environment))
            return await OrphanCleaner(env: environment).remove(groups, installedSummaries: installed)
        }.value
        if case .ready(let current) = orphans {
            orphans = .ready(current.compactMap { group in
                var group = group
                group.leftovers.removeAll { !$0.paths.isEmpty && $0.paths.allSatisfy { result.trashed[$0] != nil } }
                return group.leftovers.isEmpty ? nil : group
            })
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
            let checker = UpdateChecker(env: environment)
            return await withTaskGroup(of: AppUpdateOffer?.self) { group in
                var found: [AppUpdateOffer] = [], waiting = list[...]
                for app in waiting.prefix(6) { group.addTask { await checker.check(app: app) } }
                waiting = waiting.dropFirst(6)
                while let offer = await group.next() {
                    if let offer { found.append(offer) }
                    if let app = waiting.popFirst() { group.addTask { await checker.check(app: app) } }
                }
                return found
            }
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
                setUpdateState(id, .failed(t("Update-nya belum dicek. Cek ulang dulu, ya.")))
                continue
            }
            if offer.fromAppStore {
                setUpdateState(id, .failed(UpdateInstallError.appStoreOnly.localizedDescription))
                continue
            }
            setUpdateState(id, .downloading(0))
            let outcome = await UpdateInstaller(env: env).install(app: offer.app, offer: offer) { [weak self] in
                self?.setUpdateState(id, .installing)
            }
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

    /// Evidence from the bundle, read again as long as the bundle is there, and the other apps installed right now.
    /// `known` saves the search for apps where nothing gets removed.
    private func planInputs(for app: AppInfo, among known: [AppInfo]? = nil) async -> (AppEvidence, [InstalledAppSummary]) {
        let environment = env
        let remembered = FileIdentity(path: app.url.path) == nil ? evidenceCache[app.id] : nil
        let result = await Task.detached(priority: .userInitiated) { () -> (AppEvidence, [InstalledAppSummary]) in
            let evidence = remembered ?? BundleEvidenceCollector(env: environment).collect(app: app)
            let path = app.url.standardizedFileURL.path
            let installed = (known ?? LiveAppsService.scanApplications(in: environment))
                .filter { $0.url.standardizedFileURL.path != path }
            let others = InstalledAppSummaryBuilder.summaries(
                for: installed + LiveAppsService.copiesElsewhere(of: app, besides: installed, in: environment))
            return (evidence, InstalledAppSummaryBuilder.withSharedParts(others, target: evidence, env: environment))
        }.value
        evidenceCache[app.id] = result.0
        return result
    }

    /// The same app outside the Applications folders, on another disk for example. It uses the same settings.
    nonisolated private static func copiesElsewhere(
        of app: AppInfo, besides known: [AppInfo], in env: AppEnvironment
    ) -> [AppInfo] {
        let own = app.url.standardizedFileURL.path
        let seen = ([app] + known).compactMap { FileIdentity(path: $0.url.path) }
        return env.appLocations(app.bundleID).compactMap { url in
            let path = url.standardizedFileURL.path
            guard let identity = FileIdentity(path: path), !seen.contains(identity), !path.hasPrefix(own + "/"),
                  !path.contains("/.Trash"), !path.hasPrefix(env.trashDirectory.path + "/") else { return nil }
            return AppInfo(url: url, bundleID: app.bundleID, name: app.name, version: app.version, isProtected: false)
        }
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

/// The files that start an app for this user, switched on and off the way macOS remembers it.
struct LoginAgents {
    let env: AppEnvironment
    let evidence: AppEvidence

    private var jobs: [LaunchJob] { evidence.launchJobs.filter { $0.domain == .userAgent } }

    var areOn: Bool {
        guard !jobs.isEmpty else { return false }
        let list = launchctl(["print-disabled", "gui/\(env.uid)"]).stdout
        return jobs.contains { !list.contains("\"\($0.label)\" => disabled") }
    }

    /// Stopping alone lasts until the next login; `disable` stays.
    func set(_ on: Bool) -> Bool {
        guard !jobs.isEmpty else { return false }
        var worked = true
        for job in jobs {
            let target = LaunchJobStopper.target(job, env: env)
            guard launchctl([on ? "enable" : "disable", target]).succeeded else {
                worked = false
                continue
            }
            if on {
                // Already loaded is fine: `print` finds it.
                _ = launchctl(["bootstrap", "gui/\(env.uid)", job.plistURL.path])
                worked = launchctl(["print", target]).succeeded && worked
            } else {
                worked = LaunchJobStopper.stop(target: target, env: env) && worked
            }
        }
        return worked
    }

    private func launchctl(_ arguments: [String]) -> ProcessResult {
        env.runner.run(executable: env.runtimeTools.launchctl, arguments: arguments, timeout: 20)
    }
}
