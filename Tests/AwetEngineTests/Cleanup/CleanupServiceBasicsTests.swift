import AwetCore
import Darwin
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct CleanupServiceBasicsTests {
    @MainActor
    final class ScanRecorder {
        var snapshots: [(kind: JunkKind, states: [JunkGroup.State])] = []
        weak var service: LiveCleanupService?
        var cancelOnFirst = false

        func record(_ kind: JunkKind) {
            guard let service else { return }
            snapshots.append((kind, service.groups.map(\.state)))
            if cancelOnFirst {
                service.cancelScan()
            }
        }
    }

    @Test func groupsAreEightInOrderWithProgressPerGroup() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/TestCache/data.bin")
        )
        let recorder = ScanRecorder()
        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [],
            beforeGroup: { kind in await recorder.record(kind) }
        )
        recorder.service = service

        #expect(service.groups.map(\.kind) == JunkKind.allCases)
        #expect(service.groups.allSatisfy { $0.state == .waiting })

        await service.scan()

        #expect(service.groups.map(\.kind) == JunkKind.allCases)
        #expect(service.groups.allSatisfy { $0.state == .ready })
        #expect(!service.isScanning)
        #expect(service.lastScan != nil)
        #expect(recorder.snapshots.count == JunkKind.allCases.count)

        for (index, snapshot) in recorder.snapshots.enumerated() {
            #expect(snapshot.kind == JunkKind.allCases[index])
            for (stateIndex, state) in snapshot.states.enumerated() {
                if stateIndex < index {
                    #expect(state == .ready)
                } else if stateIndex == index {
                    #expect(state == .scanning)
                } else {
                    #expect(state == .waiting)
                }
            }
        }
    }

    @Test func scanMapsOldCategoriesAndNewSourcesToTheirTiles() async throws {
        let sandbox = try TestSandbox(shared: true)
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        // cache: old user cache
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/TestCache/data.bin")
        )
        // developer: old Xcode cache
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/com.apple.dt.Xcode/build.db")
        )
        // installer: old .dmg in Downloads
        let installer = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Downloads/OldInstaller.dmg")
        )
        try setModifiedDaysAgo(installer, 20)
        // aiTools: Claude Code CLI cache path
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/claude-cli-nodejs/cache.bin")
        )
        // largeFiles: > 100 MB file in Downloads
        try makeSparseFile(
            sandbox.home.appendingPathComponent("Downloads/BigVideo.bin"),
            size: 101 * 1024 * 1024
        )
        // mail: attachment
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Mail Downloads/attachment.bin")
        )
        // phoneBackup: completed backup folder
        let backup = sandbox.home.appendingPathComponent(
            "Library/Application Support/MobileSync/Backup/00008110-001"
        )
        try makeFixtureFile(backup.appendingPathComponent("Manifest.plist"), size: 2048)
        try makeFixtureFile(backup.appendingPathComponent("Info.plist"), size: 2048)
        try makeFixtureFile(backup.appendingPathComponent("Manifest.db"), size: 2048)
        try makeFixtureFile(backup.appendingPathComponent("data/file"), size: 2048)
        let status = try PropertyListSerialization.data(
            fromPropertyList: ["SnapshotState": "finished"],
            format: .xml,
            options: 0
        )
        try status.write(to: backup.appendingPathComponent("Status.plist"))
        // project: node_modules inside a project folder
        let project = sandbox.home.appendingPathComponent("Projects/MyApp", isDirectory: true)
        try makeFixtureFile(project.appendingPathComponent("package.json"), size: 512)
        try makeFixtureFile(
            project.appendingPathComponent("node_modules/pkg/package.json"),
            size: 1024
        )

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            projectFolders: [project],
            legacyCategories: [
                .systemJunk, .userCache, .xcodeJunk, .installers, .aiApps, .largeFiles, .mailAttachments,
            ]
        )
        await service.scan()

        #expect(service.groups.map(\.kind) == JunkKind.allCases)
        for group in service.groups {
            #expect(group.state == .ready)
            #expect(!group.items.isEmpty, "expected an item for \(group.kind)")
        }

        let cacheItem = try #require(
            service.groups.first { $0.kind == .cache }?.items.first { $0.name == "TestCache" }
        )
        #expect(cacheItem.suggested)
        #expect(cacheItem.method == .permanent)

        let projectItem = try #require(
            service.groups.first { $0.kind == .project }?.items.first
        )
        #expect(projectItem.paths.first?.lastPathComponent == "node_modules")
        #expect(projectItem.method == .trash)

        let installerItem = try #require(
            service.groups.first { $0.kind == .installer }?.items.first
        )
        #expect(!installerItem.suggested)
        #expect(installerItem.method == .trash)

        let aiItem = try #require(
            service.groups.first { $0.kind == .aiTools }?.items.first
        )
        #expect(aiItem.paths.first?.path.hasSuffix("claude-cli-nodejs") == true)

        let largeItem = try #require(
            service.groups.first { $0.kind == .largeFiles }?.items.first { $0.name == "BigVideo.bin" }
        )
        #expect(!largeItem.suggested)
        #expect(largeItem.method == .trash)

        let mailItem = try #require(
            service.groups.first { $0.kind == .mail }?.items.first
        )
        #expect(!mailItem.suggested)
        #expect(mailItem.method == .trash)

        let backupItem = try #require(
            service.groups.first { $0.kind == .phoneBackup }?.items.first
        )
        #expect(!backupItem.suggested)
        #expect(backupItem.method == .trash)
        #expect(backupItem.paths.first.map { samePath($0, backup) } == true)
    }

    @Test func cancelStopsTheScanAndLeavesGroupsWaiting() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let recorder = ScanRecorder()
        recorder.cancelOnFirst = true
        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [],
            beforeGroup: { kind in await recorder.record(kind) }
        )
        recorder.service = service

        await service.scan()

        #expect(!service.isScanning)
        #expect(recorder.snapshots.count == 1)
        #expect(service.groups.allSatisfy { $0.state == .waiting && $0.items.isEmpty })
        #expect(service.lastScan == nil)
    }

    @Test func missingFullDiskAccessMarksEveryGroup() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            hasDiskAccess: { false }
        )

        await service.scan()

        #expect(!service.hasDiskAccess)
        #expect(!service.isScanning)
        #expect(service.groups.map(\.kind) == JunkKind.allCases)
        #expect(service.groups.allSatisfy { $0.state == .needsDiskAccess && $0.items.isEmpty })
    }

    @Test func cleanRechecksAllowListAndRefusesOutsidePath() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults)
        let outside = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Documents/keep.txt"),
            size: 128
        )
        let item = JunkItem(
            id: "cache|\(outside.path)",
            name: "keep.txt",
            paths: [outside],
            bytes: 128,
            method: .permanent,
            suggested: false
        )

        let result = await service.clean([item])

        #expect(result.freedBytes == 0)
        #expect(result.failures.count == 1)
        #expect(result.failures.first?.path == outside.path)
        #expect(result.failures.first?.reason.contains("Di luar folder") == true)
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func cleanRechecksProtectionRules() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults)
        let protected = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/locked.bin")
        )
        try #require(chflags(protected.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { _ = chflags(protected.path, 0) }
        let item = JunkItem(
            id: "cache|\(protected.path)",
            name: "locked.bin",
            paths: [protected],
            bytes: 4096,
            method: .permanent,
            suggested: true
        )

        let result = await service.clean([item])

        #expect(result.failures.count == 1)
        #expect(result.failures.first?.reason == "Dilindungi sistem macOS, jadi nggak bisa dihapus.")
        #expect(FileManager.default.fileExists(atPath: protected.path))
    }

    @Test func cleanRefusesSymlinkEscapingRootAndKeepsTarget() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults)
        let secret = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Documents/secret.txt"),
            size: 64
        )
        let caches = sandbox.home.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let link = caches.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
        let item = JunkItem(
            id: "cache|\(link.path)",
            name: "escape",
            paths: [link],
            bytes: 64,
            method: .permanent,
            suggested: false
        )

        let result = await service.clean([item])

        #expect(result.failures.count == 1)
        #expect(result.failures.first?.reason.contains("Di luar folder") == true)
        #expect(FileManager.default.fileExists(atPath: secret.path))
    }

    @Test func cleanRechecksAfterScanWhenPathBecomesSymlink() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let cacheDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/SwapDir/data.bin")
        )
            .deletingLastPathComponent()
        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [.userCache]
        )
        await service.scan()
        let item = try #require(
            service.groups.first { $0.kind == .cache }?.items.first {
                $0.paths.contains { samePath($0, cacheDir) }
            }
        )
        let outsideDir = sandbox.home.appendingPathComponent("Documents/outside", isDirectory: true)
        let outsideFile = try makeFixtureFile(
            outsideDir.appendingPathComponent("keep.bin"),
            size: 64
        )
        try FileManager.default.removeItem(at: cacheDir)
        try FileManager.default.createSymbolicLink(at: cacheDir, withDestinationURL: outsideDir)

        let result = await service.clean([item])

        #expect(result.failures.count == 1)
        #expect(result.bytesByKind.isEmpty)
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    @Test func cleanUsesPermanentOrTrashPerItemAndReportsFailureInWords() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults)

        let cacheDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/OldCache/data.bin")
        ).deletingLastPathComponent()
        let cacheBytes = try #require(FileSizeCalculator.privateSize(of: cacheDir))
        let permanent = JunkItem(
            id: "cache|\(cacheDir.path)",
            name: "OldCache",
            paths: [cacheDir],
            bytes: cacheBytes,
            method: .permanent,
            suggested: true
        )

        let mavenDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent(".m2/repository/org/lib.jar")
        ).deletingLastPathComponent()
        let mavenBytes = try #require(FileSizeCalculator.privateSize(of: mavenDir))
        let trashItem = JunkItem(
            id: "developer|\(mavenDir.path)",
            name: "Maven",
            paths: [mavenDir],
            bytes: mavenBytes,
            method: .trash,
            suggested: false
        )

        let result = await service.clean([permanent, trashItem])

        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cacheDir.path))
        #expect(!FileManager.default.fileExists(atPath: mavenDir.path))
        #expect(result.freedBytes == cacheBytes)
        #expect(result.trashedBytes == mavenBytes)
        let destination = try #require(trashedDestination(in: result, for: mavenDir))
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(service.groups.first { $0.kind == .cache }?.items.isEmpty == true)

        // A Trash failure is reported in an Indonesian sentence and keeps the file.
        let failingDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent(".m2/repository/org/other.jar")
        ).deletingLastPathComponent()
        sandbox.trash.failure = TestFailure("gagal pindah")
        let failing = JunkItem(
            id: "developer|\(failingDir.path)",
            name: "Maven",
            paths: [failingDir],
            bytes: 4096,
            method: .trash,
            suggested: false
        )
        let failed = await service.clean([failing])
        #expect(failed.failures.count == 1)
        #expect(failed.failures.first?.reason.contains("Gagal menghapus") == true)
        #expect(FileManager.default.fileExists(atPath: failingDir.path))
    }

    @Test func putBackRestoresTrashedItemAndNeverOverwrites() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults)
        let file = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Mail Downloads/recover.bin"),
            size: 256,
            fill: 9
        )
        let item = JunkItem(
            id: "mail|\(file.path)",
            name: "recover.bin",
            paths: [file],
            bytes: 256,
            method: .trash,
            suggested: false
        )

        let cleaned = await service.clean([item])
        let destination = try #require(trashedDestination(in: cleaned, for: file))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: destination.path))

        let restored = await service.putBack(cleaned)
        #expect(restored.failures.isEmpty)
        #expect(restored.trashed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: file) == Data(repeating: 9, count: 256))

        // Trash again, then a different file appears at the original path.
        let secondClean = await service.clean([item])
        let secondDestination = try #require(trashedDestination(in: secondClean, for: file))
        try Data(repeating: 3, count: 16).write(to: file)

        let blocked = await service.putBack(secondClean)
        #expect(blocked.failures.count == 1)
        #expect(blocked.failures.first?.path == file.path)
        #expect(blocked.failures.first?.reason == "File di lokasi aslinya sudah ada, jadi nggak ditimpa.")
        #expect(try Data(contentsOf: file) == Data(repeating: 3, count: 16))
        #expect(FileManager.default.fileExists(atPath: secondDestination.path))
        #expect(trashedDestination(in: blocked, for: file)?.path == secondDestination.path)
    }
}
