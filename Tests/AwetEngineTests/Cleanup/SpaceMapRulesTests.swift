import AwetCore
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct SpaceMapRulesTests {
    @Test func theUsersOwnLibraryCanBeOpened() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/x.bin"))
        let map = LiveSpaceMapService(root: sandbox.home)

        await map.open(sandbox.home)

        let library = try #require(map.nodes.value?.first { $0.name == "Library" })
        #expect(library.kind == .folder)
        #expect(library.canOpen)
    }

    @Test func placesThatAreCountedElsewhereAreLeftOut() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let volumes = sandbox.root.appendingPathComponent("System/Volumes")
        try makeFixtureFile(sandbox.root.appendingPathComponent("System/own.bin"), size: 8192)
        try makeFixtureFile(volumes.appendingPathComponent("Data/Users/mine.bin"), size: 409_600)

        // The temporary folder has two spellings.
        let explorer = StorageExplorer(skippedPaths: [volumes.path, "/private" + volumes.path])

        let result = try await explorer.scan(at: sandbox.root)

        let system = try #require(result.entries.first { $0.name == "System" })
        #expect(system.fileCount == 1)
        #expect(system.allocatedSize < 409_600)
        // Opened on purpose, the same folder is measured.
        let inside = try await explorer.scan(at: volumes)
        #expect(inside.fileCount == 1)
    }

    @Test func leavingThePageStopsTheScan() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let started = LockedBox(false)
        let service = LiveSpaceMapService(
            root: sandbox.root,
            scanOverride: { _, _ in
                started.withLock { $0 = true }
                try await Task.sleep(for: .seconds(20))
                throw TestFailure("the scan ran to its end")
            },
            revealHandler: { _ in }
        )
        let clock = ContinuousClock()
        let begin = clock.now
        let page = Task { @MainActor in await service.open(sandbox.root) }
        while !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }

        page.cancel()
        await page.value

        #expect(begin.duration(to: clock.now) < .seconds(10))
        guard case .idle = service.nodes else {
            Issue.record("the map still shows as loading")
            return
        }
    }

    @Test func aLargeFolderDoesNotFillTheMemory() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        try fillWithEmptyFiles(sandbox.root, count: 40_000)
        let start = memoryMegabytes()
        let most = LockedBox(start)

        let result = try await StorageExplorer().scan(at: sandbox.root) { _ in
            let used = memoryMegabytes()
            most.withLock { $0 = max($0, used) }
        }

        #expect(result.fileCount == 40_000)
        let growth = most.withLock { $0 } - start
        #expect(growth < 80, "the scan used \(growth) MB for 40,000 files")
    }
}
