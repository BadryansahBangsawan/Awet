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

        func record(_ kind: JunkKind) {
            guard let service else { return }
            snapshots.append((kind, service.groups.map(\.state)))
        }
    }

    @Test func groupsAreEightInOrderWithProgressPerGroup() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/TestCache/data.bin")
        )
        let recorder = ScanRecorder()
        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            engineCategories: [],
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
        #expect(Set(recorder.snapshots.map(\.kind)) == Set(JunkKind.allCases))

        // Project folders are looked through next to the others, which go one after another.
        let position = JunkKind.allCases.firstIndex(of: .project)
        let others = recorder.snapshots.filter { $0.kind != .project }
        #expect(others.map(\.kind) == JunkKind.allCases.filter { $0 != .project })
        for (index, snapshot) in others.enumerated() {
            for (stateIndex, state) in snapshot.states.enumerated().filter({ $0.offset != position }).map(\.element).enumerated() {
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
        let defaults = MemoryDefaults()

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
            engineCategories: [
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

    @Test func missingFullDiskAccessMarksEveryGroup() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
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

}

@MainActor
@Suite struct FreeSpaceTests {
    @Test func theFreeSpaceIsReadAgainOnAsking() throws {
        let sandbox = try TestSandbox()
        var free: Int64 = 10
        let service = LiveCleanupService(
            homeDirectory: sandbox.home, defaults: MemoryDefaults(), hasDiskAccess: { true },
            diskProvider: { DiskSpace(totalBytes: 100, freeBytes: free) })
        free = 20
        service.refreshDisk()
        #expect(service.disk.freeBytes == 20)
    }
}
