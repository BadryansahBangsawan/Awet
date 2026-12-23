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
    @ObservationIgnored private let loginItems: (any LoginItemControl)?
    /// Apps with a job of their own that opens them at login.
    @ObservationIgnored private var selfStarting: Set<String> = []

    public convenience init(loginItems: any LoginItemControl) {
        self.init(environment: .live(), loginItems: loginItems)
    }

    init(environment: AppEnvironment, loginItems: (any LoginItemControl)? = nil) {
        self.env = environment
        self.loginItems = loginItems
    }

    // MARK: - Apps

    /// A list that is already there stays on the screen, and keeps the sizes of the apps that did not change.
    public func loadApps() async {
        if apps.value == nil { apps = .loading(progress: nil) }
        let environment = env
        async let opening = loginItems?.openingAtLogin()
        let found = await Task.detached(priority: .userInitiated) {
            LiveAppsService.scanApplications(in: environment)
        }.value
        let listed = await opening
        let known = Dictionary((apps.value ?? []).map { ($0.id, $0) }) { first, _ in first }
        apps = .ready(found.map { app in
            var app = app
            if let before = known[app.id], before.version == app.version, before.bundleID == app.bundleID {
                (app.appBytes, app.cacheBytes, app.dataBytes) = (before.appBytes, before.cacheBytes, before.dataBytes)
            }
            app.opensAtLogin = opensAtLogin(app, listed: listed)
            return app
        })
    }

    /// nil while nothing says so either way.
    private func opensAtLogin(_ app: AppInfo, listed: Set<String>?) -> Bool? {
        if selfStarting.contains(app.id) { return true }
        return listed?.contains(app.url.standardizedFileURL.path)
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
        if measured.opensAtLogin { selfStarting.insert(app.id) } else { selfStarting.remove(app.id) }
        let listed = await loginItems?.openingAtLogin()
        updateApp(app.id) { current in
            var copy = current
            copy.appBytes = measured.app
            copy.cacheBytes = sum([.cache])
            copy.dataBytes = sum([.settings, .login, .background])
            copy.opensAtLogin = opensAtLogin(app, listed: listed) ?? false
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
            if let waiting = updates.value { updates = .ready(waiting.filter { $0.app.url.path != plan.app.url.path }) }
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
            var freed: Int64 = 0
            for cache in caches {
                var isGone = true
                for url in cache.paths where !removal.delete(cache: url, of: app) { isGone = false }
                if isGone { freed = freed.saturatedSum(cache.bytes) }
            }
            return CleanResult(freedBytes: freed, failures: removal.failures)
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

    /// An app that starts itself with a job of its own is switched there; every other one through the list of macOS.
    public func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> LoginItemChange {
        let evidence = await planInputs(for: app, among: apps.value).0
        let environment = env
        let own = await Task.detached(priority: .userInitiated) { () -> Bool? in
            let agents = LoginAgents(env: environment, evidence: evidence)
            return agents.exist ? agents.set(on) : nil
        }.value
        var change: LoginItemChange = own == false ? .failed : .done
        if own != false {
            if on { selfStarting.formUnion(own == true ? [app.id] : []) } else { selfStarting.remove(app.id) }
            let isListed = await loginItems?.openingAtLogin()?.contains(app.url.standardizedFileURL.path) ?? false
            if on ? own == nil : isListed { change = await loginItems?.set(on, app: app.url) ?? .failed }
        }
        if change == .done {
            updateApp(app.id) { current in
                var copy = current
                copy.opensAtLogin = on
                return copy
            }
        }
        return change
    }

    // MARK: - Orphans

    public func scanOrphans() async {
        if apps.value?.isEmpty != false {
            await loadApps()
        }
        // A list that is already there stays on the screen.
        if orphans.value == nil { orphans = .loading(progress: nil) }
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
        // A list that is already there stays on the screen.
        if updates.value == nil { updates = .loading(progress: nil) }
        let list = apps.value ?? []
        let environment = env
        let (offers, isOffline) = await Task.detached(priority: .utility) { () -> ([AppUpdateOffer], Bool) in
            let checker = UpdateChecker(env: environment)
            return await withTaskGroup(of: UpdateChecker.Answer.self) { group in
                var found: [AppUpdateOffer] = [], waiting = list[...]
                var wasReached = false, wasOffline = false
                for app in waiting.prefix(6) { group.addTask { await checker.check(app: app) } }
                waiting = waiting.dropFirst(6)
                while let answer = await group.next() {
                    switch answer {
                    case .offer(let offer):
                        found.append(offer)
                        wasReached = true
                    case .nothing: wasReached = true
                    case .offline: wasOffline = true
                    case .notAsked: break
                    }
                    if let app = waiting.popFirst() { group.addTask { await checker.check(app: app) } }
                }
                return (found, wasOffline && !wasReached)
            }
        }.value
        // Without internet nobody knows. What was found before still counts; an empty list would claim all is new.
        if isOffline {
            if updates.value?.isEmpty != false { updates = .failed(t("Nggak ada internet, jadi belum bisa cek.")) }
            return
        }
        var byID: [String: AppUpdateOffer] = [:]
        for offer in offers { byID[offer.appID] = offer }
        updateOffers = byID
        var found = offers.map {
            AppUpdate(app: $0.app, newVersion: $0.newVersion, fromAppStore: $0.fromAppStore, state: .available)
        }
        // What happened to a row stays: an install may be running meanwhile.
        for old in updates.value ?? [] where old.state != .available {
            if let index = found.firstIndex(where: { $0.id == old.id && $0.newVersion == old.newVersion }) {
                found[index].state = old.state
            } else {
                switch old.state {
                case .downloading, .installing: found.append(old)
                case .available, .done, .failed: break
                }
            }
        }
        let updatesList = found.sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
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
                        lastOpened: env.lastOpened(appURL),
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

    private var jobs: [LaunchJob] {
        evidence.launchJobs.filter { $0.domain == .userAgent && $0.opens(evidence.appURL) }
    }

    var exist: Bool { !jobs.isEmpty }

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
