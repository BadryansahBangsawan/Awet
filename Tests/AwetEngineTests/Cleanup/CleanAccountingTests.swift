import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// The numbers the user sees are what really came back.
@MainActor
struct CleanAccountingTests {
    private func makeSlackCaches(_ sandbox: TestSandbox) throws {
        let app = sandbox.home.appendingPathComponent("Library/Application Support/Slack")
        try makeFixtureFile(app.appendingPathComponent("GPUCache/a.bin"), size: 40_960)
        try makeFixtureFile(app.appendingPathComponent("Code Cache/b.bin"), size: 409_600)
        try makeFixtureFile(app.appendingPathComponent("Service Worker/CacheStorage/c.bin"), size: 4_096_000)
    }

    @Test func everyFolderOfAnItemGoesAndCounts() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeSlackCaches(sandbox)
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, engineCategories: [])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        #expect(item.paths.count == 3)

        let result = await service.clean([item])

        #expect(item.paths.filter(exists).isEmpty)
        #expect(result.failures.isEmpty)
        #expect(result.freedBytes == 4_546_560)
        #expect(result.bytesByKind == [.cache: 4_546_560])
        #expect(service.items(.cache).isEmpty)
    }

    @Test func anItemThatLostOnlySomeFoldersStaysWithTheRest() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeSlackCaches(sandbox)
        let inUse = LockedBox<[String: String]>([:])
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [], openFiles: { OpenFiles(inUse.withLock { $0 }) })
        await service.scan()
        let item = try #require(service.items(.cache).first)
        let kept = try #require(item.paths.first { $0.lastPathComponent == "Code Cache" })
        inUse.withLock { $0 = [kept.path: "App"] }

        let result = await service.clean([item])

        #expect(result.failures.map(\.path) == [kept.path])
        #expect(result.freedBytes == 4_546_560 - 409_600)
        let left = try #require(service.items(.cache).first)
        #expect(left.paths.map(\.path) == [kept.path])
        #expect(left.bytes == 409_600)

        inUse.withLock { $0 = [:] }
        let second = await service.clean([left])
        #expect(second.freedBytes == 409_600)
        #expect(!exists(kept))
    }

    @Test func aFileThatWasAlreadyGoneCountsAsNothing() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        let file = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/data.bin"), size: 409_600)
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, engineCategories: [.userCache])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        try FileManager.default.removeItem(at: file.deletingLastPathComponent())

        let result = await service.clean([item])

        #expect(result.freedBytes == 0)
        #expect(result.bytesByKind.isEmpty)
        #expect(service.items(.cache).isEmpty)
        #expect(service.history.isEmpty)
    }

    @Test func freeSpaceIsReadAgainAfterACleanNotGuessed() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/data.bin"))
        let free = LockedBox<Int64>(100)
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [.userCache],
            diskProvider: { DiskSpace(totalBytes: 1000, freeBytes: free.withLock { $0 }) }
        )
        await service.scan()
        free.withLock { $0 = 333 }

        _ = await service.clean(service.items(.cache))

        #expect(service.disk.freeBytes == 333)
    }

    @Test func holesAndFilesSharedWithAStoreGiveNothingBack() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeSparseFile(sandbox.home.appendingPathComponent("Downloads/vm.img"), size: 101 * 1024 * 1024)
        let installer = try makeSparseFile(sandbox.home.appendingPathComponent("Downloads/old.dmg"), size: 50 * 1024 * 1024)
        try setModifiedDaysAgo(installer, 40)
        let store = try makeFixtureFile(sandbox.home.appendingPathComponent("store/pkg.js"), size: 4_096_000)
        let project = sandbox.home.appendingPathComponent("Projects/App")
        try makeFixtureFile(project.appendingPathComponent("package.json"), size: 10)
        try makeFixtureFile(project.appendingPathComponent("node_modules/a/package.json"))
        try FileManager.default.linkItem(at: store, to: project.appendingPathComponent("node_modules/a/pkg.js"))
        let cache = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/own.bin"))
        try FileManager.default.linkItem(at: store, to: cache.deletingLastPathComponent().appendingPathComponent("pkg.js"))
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, projectFolders: [project],
            engineCategories: [.largeFiles, .installers, .userCache]
        )

        await service.scan()

        #expect(service.items(.largeFiles).map(\.bytes) == [0])
        #expect(service.items(.installer).map(\.bytes) == [0])
        #expect(service.items(.project).map(\.bytes) == [4096])
        #expect(service.items(.cache).map(\.bytes) == [4096])
    }

    @Test func hardLinksThatAllGoCountOnce() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let folder = sandbox.root.appendingPathComponent("folder")
        let file = try makeFixtureFile(folder.appendingPathComponent("a.bin"), size: 409_600)
        try FileManager.default.linkItem(at: file, to: folder.appendingPathComponent("b.bin"))
        #expect(FileSizeCalculator.privateSize(of: folder) == 409_600)
    }

    @Test func twoCleansAtOnceRunOneAfterTheOther() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        for index in 0..<100 {
            try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App\(index)/data.bin"))
        }
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, engineCategories: [.userCache])
        await service.scan()
        let items = service.items(.cache)
        #expect(items.count == 100)

        let all = Task { @MainActor in await service.clean(items) }
        let one = Task { @MainActor in
            let result = await service.clean(Array(items.prefix(1)))
            return (result, service.isCleaning, service.items(.cache).count)
        }
        let first = await all.value
        let (second, stillCleaning, itemsLeft) = await one.value

        #expect(first.freedBytes + second.freedBytes == 100 * 4096)
        #expect((first.bytesByKind[.cache] ?? 0) + (second.bytesByKind[.cache] ?? 0) == 100 * 4096)
        #expect(itemsLeft == 0, "the second clean returned while the first was still at work")
        #expect(!stillCleaning)
        #expect(!service.isCleaning)
    }

    @Test func puttingBackRestoresTheFileTheHistoryAndNeverOverwrites() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        let file = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Mail Downloads/recover.bin"), size: 8192, fill: 9
        )
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, engineCategories: [.mailAttachments])
        await service.scan()
        let cleaned = await service.clean(service.items(.mail))
        let trashed = try #require(trashedDestination(in: cleaned, for: file))
        #expect(!exists(file))
        #expect(service.history.map(\.trashedBytes) == [8192])

        let restored = await service.putBack(cleaned)

        #expect(restored.failures.isEmpty)
        #expect(restored.trashed.isEmpty)
        #expect(!exists(trashed))
        #expect(try Data(contentsOf: file) == Data(repeating: 9, count: 8192))
        #expect(service.history.isEmpty)

        // Trash it again; then another file takes its place.
        await service.scan()
        let again = await service.clean(service.items(.mail))
        let secondCopy = try #require(trashedDestination(in: again, for: file))
        try Data(repeating: 3, count: 16).write(to: file)

        let blocked = await service.putBack(again)

        #expect(blocked.failures.map(\.reason) == ["File di lokasi aslinya sudah ada, jadi nggak ditimpa."])
        #expect(try Data(contentsOf: file) == Data(repeating: 3, count: 16))
        #expect(exists(secondCopy))
        #expect(trashedDestination(in: blocked, for: file)?.path == secondCopy.path)
        #expect(service.history.map(\.trashedBytes) == [8192])
    }

    @Test func aDeleteThatStopsHalfwayCountsWhatWentAndShowsTheRest() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let cache = sandbox.home.appendingPathComponent("Library/Caches/App")
        for index in 0..<40 { try makeFixtureFile(cache.appendingPathComponent("part\(index)/a.bin"), size: 40_960) }
        // A read-only folder is no obstacle; a locked file is.
        let locked = cache.appendingPathComponent("part7/a.bin").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked) }
        let service = makeCleanupService(sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.userCache])
        await service.scan()
        let item = try #require(service.items(.cache).first)
        #expect(item.bytes == 40 * 40_960)

        let result = await service.clean([item])

        let left = FileSizeCalculator.directorySize(of: cache)
        try #require(left > 0 && left < item.bytes, "the delete did not stop halfway")
        #expect(result.failures.map(\.path) == [cache.path])
        #expect(result.freedBytes == item.bytes - left)
        #expect(result.bytesByKind == [.cache: item.bytes - left])
        #expect(service.items(.cache).map(\.bytes) == [left])
        #expect(service.history.map(\.freedBytes) == [item.bytes - left])
    }
}
