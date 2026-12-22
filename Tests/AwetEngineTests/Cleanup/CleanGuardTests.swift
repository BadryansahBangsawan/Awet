import AwetCore
import Darwin
import Foundation
import Testing
@testable import AwetEngine

/// What `clean` refuses, and that the rules decide how something leaves.
@MainActor
struct CleanGuardTests {
    @Test func itemsThatNoScanFoundAreRefused() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [])
        await service.scan()

        for folder in ["Library/Caches/App", "Library/Application Support", "Library/Preferences", "Documents"] {
            let root = sandbox.home.appendingPathComponent(folder)
            try makeFixtureFile(root.appendingPathComponent("login.db"))
            let item = JunkItem(
                id: "cache|\(root.path)", name: "x", paths: [root], bytes: 1, method: .permanent, suggested: true
            )
            let result = await service.clean([item])
            #expect(exists(root), "\(folder) was removed without a scan")
            #expect(result.failures.map(\.reason) == ["Belum ada di hasil scan terakhir. Scan ulang dulu."])
            #expect(result.freedBytes == 0)
        }
    }

    @Test func aScannedItemWithAnotherPathIsRefused() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/data.bin"))
        let other = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/Other.bin"))
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [.userCache])
        await service.scan()
        var item = try #require(service.items(.cache).first { $0.name == "App" })
        item.paths = [other]

        let result = await service.clean([item])

        #expect(result.failures.count == 1)
        #expect(exists(other))
    }

    /// The last line of defence, below the check on the scan.
    @Test func theEngineNeverRemovesAFolderAllAppsShare() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let engine = CleaningEngine(
            homeDirectory: sandbox.home,
            cleanupLog: CleanupLog(fileURL: sandbox.root.appendingPathComponent("log")),
            varFolderRoots: [],
            exclusions: { [] }
        )
        for name in ["Application Support", "Preferences", "Containers", "Group Containers", "LaunchAgents", "Caches"] {
            let root = sandbox.home.appendingPathComponent("Library/\(name)")
            try makeFixtureFile(root.appendingPathComponent("app/login.db"))
            let item = CleanableItem(
                name: name, path: root.path, size: 1, category: .userCache, isSelected: true, lastModified: nil
            )
            let result = await engine.cleanItems([item]) { _ in }
            #expect(exists(root), "\(name) was removed")
            #expect(result.refusals[root.path] == .outsideAllowedFolders)
        }
    }

    @Test func thePersonalFilesGoToTheTrashWhateverTheCallerSays() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let emulator = sandbox.home.appendingPathComponent(".android/avd/Pixel.avd")
        try makeFixtureFile(emulator.appendingPathComponent("userdata.img"))
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [])
        await service.scan()
        var item = try #require(service.items(.largeFiles).first)
        item.method = .permanent

        let result = await service.clean([item])

        #expect(sandbox.trash.movedPaths == [emulator.path])
        #expect(result.freedBytes == 0)
        #expect(result.trashedBytes == item.bytes)
    }

    @Test func aFolderExcludedAfterTheScanStays() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let file = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/data.bin"))
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [.userCache])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        service.exclude(file.deletingLastPathComponent().path)

        let result = await service.clean([item])

        #expect(exists(file))
        #expect(result.failures.first?.reason == "Folder ini ada di daftar kecualian.")
    }

    @Test func aFolderLockedAfterTheScanStays() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let folder = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/App/data.bin")
        ).deletingLastPathComponent()
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [.userCache])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        try #require(chflags(folder.path, UInt32(UF_IMMUTABLE)) == 0)

        let result = await service.clean([item])

        #expect(result.failures.first?.reason == "Dilindungi macOS, jadi nggak bisa dihapus.")
        #expect(exists(folder))
    }

    @Test func aFolderSwappedForALinkAfterTheScanStays() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let folder = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/App/data.bin")
        ).deletingLastPathComponent()
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [.userCache])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        let outside = try makeFixtureFile(sandbox.home.appendingPathComponent("Documents/outside/keep.bin"))
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside.deletingLastPathComponent())

        let result = await service.clean([item])

        #expect(result.failures.first?.reason == "Di luar folder yang boleh dibersihkan Awet.")
        #expect(result.bytesByKind.isEmpty)
        #expect(exists(outside))
    }

    /// The reason comes from what happened, not from words in a path.
    @Test func aFailedTrashMoveIsExplainedAsThat() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let file = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Mail Downloads/excluded trash.pdf"))
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [.mailAttachments])
        await service.scan()
        let item = try #require(service.items(.mail).first)
        sandbox.trash.failure = NSError(
            domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
            userInfo: [NSLocalizedDescriptionKey: "no access to the trash"]
        )

        let result = await service.clean([item])

        #expect(result.failures.first?.reason == "Gagal dipindah ke Trash: no access to the trash")
        #expect(exists(file))
        #expect(service.items(.mail).count == 1)
    }
}
