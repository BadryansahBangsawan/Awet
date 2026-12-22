import Darwin
import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class DeviceBackupServiceTests {
    private var home: URL!
    private var backupRoot: URL { home.appendingPathComponent("Library/Application Support/MobileSync/Backup") }

    init() throws {
        home = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent("PureMacBackupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: true)
    }

    deinit {
        if let home { try? FileManager.default.removeItem(at: home) }
    }

    @Test func scanMeasuresAllocatedStorageAndListsOnlyChildFolders() async throws {
        let backup = try makeBackup("phone")
        let file = backup.appendingPathComponent("payload")
        try Data(repeating: 7, count: 8192).write(to: file)
        try FileManager.default.linkItem(at: file, to: backup.appendingPathComponent("same-storage"))
        try Data("ignore".utf8).write(to: backupRoot.appendingPathComponent("not-a-folder"))

        let result = try await service().scan()

        let item = try #require(result.backups.first)
        #expect((result.backups.count) == (1))
        #expect((item.url) == (backup))
        let markerSize = try ["Manifest.plist", "Info.plist", "Status.plist", "Manifest.db"].reduce(Int64(0)) {
            try $0 + allocatedBytes(backup.appendingPathComponent($1))
        }
        #expect((item.allocatedSize) == (try allocatedBytes(backup) + allocatedBytes(file) + markerSize))
        #expect(result.issues.isEmpty)
    }

    @Test func validSelectionUsesTrashAndReportsFailuresWithoutPermanentFallback() async throws {
        let first = try makeBackup("phone")
        let second = try makeBackup("tablet")
        let trash = home.appendingPathComponent("FixtureTrash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let instance = service { url in
            if url == second { throw POSIXError(.EACCES) }
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
        let scan = try await instance.scan()

        let result = try await instance.trash(scan.backups)

        #expect((result.removedPaths) == ([first.path]))
        #expect((result.errors.count) == (1))
        #expect(FileManager.default.fileExists(atPath: trash.appendingPathComponent("phone").path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: backupRoot.path))
    }

    @Test func nestedSymlinkRejectsEntireBackupWithoutFollowingTarget() async throws {
        let backup = try makeBackup("phone")
        let target = home.appendingPathComponent("private-data")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: backup.appendingPathComponent("linked"), withDestinationURL: target)

        let result = try await service().scan()

        #expect(result.backups.isEmpty)
        #expect((result.issues.count) == (1))
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func symlinkedBackupRootIsRejected() async throws {
        let target = home.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: backupRoot, to: target)
        try FileManager.default.createSymbolicLink(at: backupRoot, withDestinationURL: target)

        let result = try await service().scan()

        #expect(result.backups.isEmpty)
        #expect((result.issues.count) == (1))
    }

    @Test func symlinkedParentIsRejected() async throws {
        let library = home.appendingPathComponent("Library")
        let target = home.appendingPathComponent("MovedLibrary")
        try FileManager.default.moveItem(at: library, to: target)
        try FileManager.default.createSymbolicLink(at: library, withDestinationURL: target)

        let result = try await service().scan()

        #expect(result.backups.isEmpty)
        #expect((result.issues.count) == (1))
    }

    @Test func changedDescendantRefusesTrash() async throws {
        let backup = try makeBackup("phone")
        let payload = backup.appendingPathComponent("payload")
        try Data("old".utf8).write(to: payload)
        let instance = service { _ in Issue.record("Changed backup must not reach Trash") }
        let scan = try await instance.scan()
        try Data("changed content".utf8).write(to: payload)

        let result = try await instance.trash(scan.backups)

        #expect(result.removedPaths.isEmpty)
        #expect((result.errors.count) == (1))
    }

    @Test func replacedBackupAndAddedSymlinkRefuseTrash() async throws {
        let backup = try makeBackup("phone")
        let instance = service { _ in Issue.record("Replaced backup must not reach Trash") }
        let scan = try await instance.scan()
        let moved = home.appendingPathComponent("old-backup")
        try FileManager.default.moveItem(at: backup, to: moved)
        try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: moved)

        let result = try await instance.trash(scan.backups)

        #expect(result.removedPaths.isEmpty)
        #expect((result.errors.count) == (1))
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }

    @Test func exclusionAddedAfterScanProtectsBackupAndItsContainingFolder() async throws {
        let backup = try makeBackup("phone")
        let selected = try await service().scan().backups
        let instance = DeviceBackupService(
            cleanupLog: .test,
            homeDirectory: home,
            trashHandler: { _ in Issue.record("Excluded backup must not reach Trash") },
            exclusions: { [backup.appendingPathComponent("preserve").path] }
        )

        let result = try await instance.trash(selected)
        let scan = try await instance.scan()

        #expect(result.removedPaths.isEmpty)
        #expect((result.errors.count) == (1))
        #expect(scan.backups.isEmpty)
        #expect((scan.issues.count) == (1))
    }

    @Test func backupFromAnotherRootCannotBeTrashed() async throws {
        _ = try makeBackup("phone")
        let scan = try await service().scan()
        let instance = DeviceBackupService(
            cleanupLog: .test,
            homeDirectory: home.appendingPathComponent("another-home"),
            trashHandler: { _ in Issue.record("Foreign backup must not reach Trash") },
            exclusions: { [] }
        )

        let result = try await instance.trash(scan.backups)

        #expect(result.removedPaths.isEmpty)
        #expect((result.errors.count) == (1))
    }

    @Test func scanLimitNeverReturnsPartiallyMeasuredBackup() async throws {
        let backup = try makeBackup("phone")
        try Data("payload".utf8).write(to: backup.appendingPathComponent("payload"))
        let instance = DeviceBackupService(cleanupLog: .test, homeDirectory: home, exclusions: { [] }, maxEntries: 1)

        let result = try await instance.scan()

        #expect(result.backups.isEmpty)
        #expect((result.issues.count) == (1))
    }

    @Test func missingBackupRootIsEmpty() async throws {
        try FileManager.default.removeItem(at: backupRoot)

        let result = try await service().scan()

        #expect(result.backups.isEmpty)
        #expect(result.issues.isEmpty)
    }

    @Test func unrecognizedAndInProgressFoldersAreNotOffered() async throws {
        try FileManager.default.createDirectory(at: backupRoot.appendingPathComponent("unrecognized"), withIntermediateDirectories: true)
        let inProgress = try makeBackup("active")
        let status = try PropertyListSerialization.data(fromPropertyList: ["SnapshotState": "in-progress"], format: .binary, options: 0)
        try status.write(to: inProgress.appendingPathComponent("Status.plist"))

        let result = try await service().scan()

        #expect(result.backups.isEmpty)
        #expect((result.issues.count) == (2))
    }

    @Test func backupThatBecomesActiveIsNotTrashed() async throws {
        let backup = try makeBackup("phone")
        let instance = service { _ in Issue.record("An active backup must not reach Trash") }
        let scan = try await instance.scan()
        let status = try PropertyListSerialization.data(fromPropertyList: ["SnapshotState": "in-progress"], format: .binary, options: 0)
        try status.write(to: backup.appendingPathComponent("Status.plist"))

        let result = try await instance.trash(scan.backups)

        #expect(result.removedPaths.isEmpty)
        #expect((result.errors.count) == (1))
    }

    @Test func cancellationPreservesPartialRemovalReport() async throws {
        _ = try makeBackup("phone")
        _ = try makeBackup("tablet")
        let instance = service { _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let scan = try await instance.scan()
        let task = Task { try await instance.trash(scan.backups) }

        let result = try await task.value

        #expect((result.removedPaths.count) == (1))
        #expect((result.errors.count) == (1))
        #expect(result.errors[0].contains("dibatalin"))
    }

    private func service(trashHandler: ((URL) throws -> Void)? = nil) -> DeviceBackupService {
        DeviceBackupService(cleanupLog: .test, homeDirectory: home, trashHandler: trashHandler, exclusions: { [] })
    }

    private func makeBackup(_ name: String) throws -> URL {
        let url = backupRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let marker = try PropertyListSerialization.data(fromPropertyList: ["Fixture": true], format: .binary, options: 0)
        for name in ["Manifest.plist", "Info.plist"] { try marker.write(to: url.appendingPathComponent(name)) }
        let status = try PropertyListSerialization.data(fromPropertyList: ["SnapshotState": "finished"], format: .binary, options: 0)
        try status.write(to: url.appendingPathComponent("Status.plist"))
        try Data("fixture manifest".utf8).write(to: url.appendingPathComponent("Manifest.db"))
        return url
    }

    private func allocatedBytes(_ url: URL) throws -> Int64 {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(.EIO) }
        return Int64(info.st_blocks) * 512
    }
}
