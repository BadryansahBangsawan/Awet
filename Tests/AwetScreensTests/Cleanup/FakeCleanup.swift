import AwetCore
import Foundation
import Observation

/// A cleaning service that only remembers what it was asked. It touches nothing on disk.
@MainActor
@Observable
final class FakeCleanup: CleanupService {
    var disk = DiskSpace(totalBytes: 227_000_000_000, freeBytes: 17_800_000_000)
    var groups = DemoCleanup.full
    var isScanning = false
    var isCleaning = false
    var lastScan: Date? = Demo.now
    var hasDiskAccess = true
    var history: [CleanRecord] = []
    var excludedPaths: [String] = []
    var projectFolders: [ProjectFolder] = []
    var answer = ProjectFolderAnswer.added
    var schedule = CleanSchedule()
    var lastScheduledClean: ScheduledClean?
    var trash: TrashContent?
    private(set) var scans = 0
    private(set) var diskReads = 0

    var refused: [CleanResult.Failure] = []
    var putBackFailures: [CleanResult.Failure] = []
    private(set) var cleaned: [[JunkItem]] = []
    private(set) var putBackRequests: [CleanResult] = []

    func scan() async { scans += 1 }
    func cancelScan() {}
    func clean(_ items: [JunkItem]) async -> CleanResult {
        cleaned.append(items)
        let failed = Set(refused.map(\.path))
        let gone = items.filter { item in !item.paths.contains { failed.contains($0.path) } }
        for i in groups.indices { groups[i].items.removeAll { gone.contains($0) } }
        let trash = gone.filter { $0.method == .trash }
        let freed = gone.filter { $0.method == .permanent }.reduce(0) { $0 + $1.bytes }
        disk.freeBytes += freed
        return CleanResult(
            freedBytes: freed, trashedBytes: trash.reduce(0) { $0 + $1.bytes }, failures: refused,
            trashed: Dictionary(uniqueKeysWithValues: trash.flatMap(\.paths).map {
                ($0, URL(fileURLWithPath: "/demo/trash/\($0.lastPathComponent)"))
            }))
    }
    func putBack(_ result: CleanResult) async -> CleanResult {
        putBackRequests.append(result)
        let failed = Set(putBackFailures.map(\.path))
        return CleanResult(failures: putBackFailures, trashed: result.trashed.filter { failed.contains($0.key.path) })
    }
    func exclude(_ path: String) {}
    func include(_ path: String) {}
    func addProjectFolder(_ url: URL) -> ProjectFolderAnswer {
        if answer == .added { projectFolders.append(ProjectFolder(path: url.path)) }
        return answer
    }
    func removeProjectFolder(_ path: String) { projectFolders.removeAll { $0.path == path } }
    func setSchedule(_ schedule: CleanSchedule) {}
    @ObservationIgnored var accessReads = 0
    func refreshDiskAccess() { accessReads += 1 }
    func refreshDisk() { diskReads += 1 }
    @ObservationIgnored var trashReads = 0
    @ObservationIgnored var emptied = 0
    @ObservationIgnored var trashFailures: [CleanResult.Failure] = []
    func refreshTrash() async { trashReads += 1 }
    func emptyTrash() async -> CleanResult {
        emptied += 1
        let freed = trash?.bytes ?? 0
        trash = TrashContent(bytes: 0, count: 0)
        return CleanResult(freedBytes: freed, failures: trashFailures)
    }
}
