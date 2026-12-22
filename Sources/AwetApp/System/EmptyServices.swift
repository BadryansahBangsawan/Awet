import AwetCore
import Foundation
import Observation

// Stand-ins for the engines that are not wired yet. They report loading or nothing, never invented data.

@MainActor @Observable
final class EmptyCleanup: CleanupService {
    /// The volume's real size, so the disk tank is not a made-up full one.
    let disk: DiskSpace
    let groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
    /// Reads as "still looking": nothing has been scanned, so nothing may be called clean.
    let isScanning = true
    let isCleaning = false
    let lastScan: Date? = nil
    let hasDiskAccess = true
    let history: [CleanRecord] = []
    let excludedPaths: [String] = []
    let schedule = CleanSchedule()

    init(disk: DiskSpace? = nil) {
        self.disk = disk ?? Volume.space() ?? DiskSpace(totalBytes: 0, freeBytes: 0)
    }

    func scan() async {}
    func cancelScan() {}
    func clean(_ items: [JunkItem]) async -> CleanResult { CleanResult() }
    func putBack(_ result: CleanResult) async -> CleanResult { CleanResult() }
    func exclude(_ path: String) {}
    func include(_ path: String) {}
    func setSchedule(_ schedule: CleanSchedule) {}
    func openDiskAccessSettings() {}
    func refreshDiskAccess() {}
}

/// Size and free space of the startup volume, counted as Finder does.
enum Volume {
    static func space(of url: URL = URL(fileURLWithPath: "/")) -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DiskSpace(totalBytes: Int64(total), freeBytes: free)
    }
}

@MainActor @Observable
final class EmptyDuplicates: DuplicateService {
    let files: Loadable<[DuplicateSet]> = .idle
    let photos: Loadable<[DuplicateSet]> = .idle
    func scanFiles() async {}
    func scanPhotos() async {}
    func cancel() {}
    func trash(_ urls: [URL]) async -> CleanResult { CleanResult() }
}

@MainActor @Observable
final class EmptySpaceMap: SpaceMapService {
    let root = URL(fileURLWithPath: "/")
    let nodes: Loadable<[SpaceNode]> = .idle
    func open(_ url: URL) async {}
    func reveal(_ url: URL) {}
}

@MainActor @Observable
final class EmptyApps: AppsService {
    let apps: Loadable<[AppInfo]> = .idle
    let orphans: Loadable<[OrphanGroup]> = .idle
    let updates: Loadable<[AppUpdate]> = .idle
    var requestedUninstall: URL?

    func loadApps() async {}
    func measure(_ app: AppInfo) async {}
    func plan(for app: AppInfo) async -> UninstallPlan { UninstallPlan(app: app, leftovers: []) }
    func uninstall(_ plan: UninstallPlan, only ids: Set<String>) async -> UninstallResult {
        UninstallResult(removed: [], remaining: plan.leftovers)
    }
    func putBack(_ result: UninstallResult) async -> CleanResult { CleanResult() }
    func clearCache(of app: AppInfo) async -> CleanResult { CleanResult() }
    func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> Bool { false }
    func scanOrphans() async {}
    func remove(_ orphans: [OrphanGroup]) async -> CleanResult { CleanResult() }
    func checkUpdates() async {}
    func update(_ ids: [String]) async {}
    func openAppStore() {}
}
