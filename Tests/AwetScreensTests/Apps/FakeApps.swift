import AwetCore
import Foundation
import Observation

/// A service that answers what the test scripted and records what the screen asked for. It touches no file.
@MainActor
@Observable
final class FakeApps: AppsService {
    var apps: Loadable<[AppInfo]> = .ready([])
    var orphans: Loadable<[OrphanGroup]> = .ready([])
    var updates: Loadable<[AppUpdate]> = .ready([])
    var requestedUninstall: URL?

    var leftovers: [Leftover] = []
    var removal: ((Set<String>) -> UninstallResult)?
    var cacheResult = CleanResult()
    var removeResult = CleanResult()
    /// What the next put back leaves in the Trash.
    var restoreLeaves = CleanResult()
    private(set) var restoreRequests: [[URL: URL]] = []
    var loginChange = LoginItemChange.done
    /// The size a measurement finds, by name.
    var sizes: [String: Int64] = [:]
    /// Holds an action open until the test lets go, to press the button a second time.
    @ObservationIgnored var gate = Gate()

    private(set) var calls: [String] = []

    func loadApps() async { calls.append("load") }
    func measure(_ app: AppInfo) async {
        calls.append("measure \(app.name)")
        await Task.yield()
        if let bytes = sizes[app.name] { change(app) { $0.appBytes = bytes } }
    }
    func change(_ app: AppInfo, _ edit: (inout AppInfo) -> Void) {
        guard case .ready(var list) = apps, let i = list.firstIndex(where: { $0.id == app.id }) else { return }
        edit(&list[i])
        apps = .ready(list)
    }
    func plan(for app: AppInfo) async -> UninstallPlan { UninstallPlan(app: app, leftovers: leftovers) }
    func uninstall(_ plan: UninstallPlan, only ids: Set<String>) async -> UninstallResult {
        calls.append("uninstall \(ids.sorted().joined(separator: ","))")
        await gate.pass()
        return removal?(ids)
            ?? UninstallResult(removed: plan.leftovers.filter { ids.contains($0.id) }, remaining: [])
    }
    func putBack(_ result: UninstallResult) async -> CleanResult {
        calls.append("putBack")
        restoreRequests.append(result.trashed)
        return restoreLeaves
    }
    func clearCache(of app: AppInfo) async -> CleanResult {
        calls.append("cache \(app.name)")
        await gate.pass()
        return cacheResult
    }
    func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> LoginItemChange {
        if loginChange == .done { change(app) { $0.opensAtLogin = on } }
        return loginChange
    }
    func scanOrphans() async { calls.append("scan") }
    func remove(_ orphans: [OrphanGroup]) async -> CleanResult {
        calls.append("remove \(orphans.map(\.id).joined(separator: ","))")
        await gate.pass()
        return removeResult
    }
    func checkUpdates() async { calls.append("check") }
    func update(_ ids: [String]) async {
        calls.append("update \(ids.count)")
        await gate.pass()
    }
    func openAppStore() { calls.append("store") }
}

@MainActor
final class Gate {
    private var isShut = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func shut() { isShut = true }
    func pass() async {
        if isShut { await withCheckedContinuation { waiting.append($0) } }
    }
    func open() {
        isShut = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

func app(_ name: String, bytes: Int64? = 100, opened: Date? = nil, protected: Bool = false) -> AppInfo {
    AppInfo(
        url: URL(fileURLWithPath: "/fake/Applications/\(name).app"), bundleID: "test.\(name)", name: name,
        version: "1", appBytes: bytes, lastOpened: opened, isProtected: protected)
}

func finding(
    _ id: String, _ kind: LeftoverKind, _ layer: RootLayer = .deep, bytes: Int64 = 10, paths: Int = 1,
    ownership: Leftover.Ownership = .proven("test")
) -> Leftover {
    Leftover(
        id: id, kind: kind, layer: layer,
        paths: (0..<paths).map { URL(fileURLWithPath: "/fake/\(id)/\($0)") }, bytes: bytes, ownership: ownership)
}
