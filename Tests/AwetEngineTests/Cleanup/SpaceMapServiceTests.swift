import AwetCore
import Foundation
import Testing
@testable import AwetEngine

actor ScanFlag {
    private var started = false
    private var completedA = false
    func markStarted() { started = true }
    func markCompletedA() { completedA = true }
    func hasStarted() -> Bool { started }
    func hasCompletedA() -> Bool { completedA }
}

@MainActor
struct SpaceMapServiceTests {
    private func makeResult(root: URL, entries: [StorageEntry]) -> StorageScanResult {
        StorageScanResult(
            rootURL: root,
            entries: entries,
            totalAllocatedSize: entries.reduce(0) { $0 + $1.allocatedSize },
            fileCount: entries.reduce(0) { $0 + $1.fileCount },
            directoryCount: entries.reduce(0) { $0 + $1.directoryCount },
            inaccessibleCount: 0,
            skippedCount: 0
        )
    }

    private func makeEntry(root: URL, name: String, bytes: Int64, kind: StorageEntry.Kind = .directory) -> StorageEntry {
        StorageEntry(
            url: root.appendingPathComponent(name),
            kind: kind,
            allocatedSize: bytes,
            fileCount: kind == .file ? 1 : 0,
            directoryCount: kind == .directory ? 1 : 0,
            inaccessibleCount: 0,
            skippedCount: 0
        )
    }

    @Test func smallRestMergesIntoOneLainnyaNodeAndCapsAtTwelve() async throws {
        let root = try TestSandbox().root
        let entries = (1...15).map { index in
            makeEntry(root: root, name: "item\(String(format: "%02d", index))", bytes: Int64(16 - index) * 1000)
        }
        let result = makeResult(root: root, entries: entries)
        let service = LiveSpaceMapService(
            root: root,
            scanOverride: { _, _ in result },
            revealHandler: { _ in }
        )

        await service.open(root)

        guard case .ready(let nodes) = service.nodes else {
            Issue.record("space map did not become ready")
            return
        }
        #expect(nodes.count == 12)
        #expect(nodes.filter { $0.name == "Lainnya" }.count == 1)
        let lainnya = try #require(nodes.first { $0.name == "Lainnya" })
        #expect(lainnya.bytes == 4000 + 3000 + 2000 + 1000)
        #expect(lainnya.kind == .other)
        #expect(!lainnya.canOpen)
        #expect(lainnya.url.path == root.path)
        #expect(nodes.map(\.bytes) == nodes.map(\.bytes).sorted(by: >))

        // Twelve or fewer entries are all shown with no merged node.
        let smallEntries = (1...3).map { index in
            makeEntry(root: root, name: "small\(index)", bytes: Int64(index) * 100)
        }
        let smallResult = makeResult(root: root, entries: smallEntries)
        let smallService = LiveSpaceMapService(
            root: root,
            scanOverride: { _, _ in smallResult },
            revealHandler: { _ in }
        )
        await smallService.open(root)
        guard case .ready(let smallNodes) = smallService.nodes else {
            Issue.record("small space map did not become ready")
            return
        }
        #expect(smallNodes.count == 3)
        #expect(!smallNodes.contains { $0.name == "Lainnya" })
        #expect(smallNodes.first?.name == "small3")
    }

    @Test func folderNodesUsePrivateSizeSoClonesCountAsZero() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let folder = sandbox.root.appendingPathComponent("space", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let solo = try makeFixtureFile(folder.appendingPathComponent("solo.bin"), size: 32 * 1024)
        let original = try makeFixtureFile(folder.appendingPathComponent("original.bin"), size: 64 * 1024)
        let clone = folder.appendingPathComponent("clone.bin")
        #expect(clonefile(original.path, clone.path, 0) == 0)

        let service = LiveSpaceMapService(root: folder)
        await service.open(folder)

        guard case .ready(let nodes) = service.nodes else {
            Issue.record("space map did not become ready")
            return
        }
        let soloNode = try #require(nodes.first { $0.name == "solo.bin" })
        let originalNode = try #require(nodes.first { $0.name == "original.bin" })
        let cloneNode = try #require(nodes.first { $0.name == "clone.bin" })
        #expect(soloNode.bytes > 0)
        #expect(soloNode.bytes == FileSizeCalculator.privateSize(of: solo))
        #expect(originalNode.bytes == FileSizeCalculator.privateSize(of: original))
        #expect(cloneNode.bytes == 0)
        #expect(cloneNode.kind == .other)
        #expect(!cloneNode.canOpen)
    }

    @Test func openingAnotherFolderCancelsThePreviousScan() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let folderA = sandbox.root.appendingPathComponent("A", isDirectory: true)
        let folderB = sandbox.root.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        let flag = ScanFlag()
        let resultA = makeResult(root: folderA, entries: [
            makeEntry(root: folderA, name: "from-A", bytes: 999_000),
        ])
        let resultB = makeResult(root: folderB, entries: [
            makeEntry(root: folderB, name: "from-B", bytes: 1234),
        ])
        let service = LiveSpaceMapService(
            root: folderA,
            scanOverride: { url, _ in
                await flag.markStarted()
                if url.lastPathComponent == "A" {
                    try await Task.sleep(for: .seconds(5))
                    await flag.markCompletedA()
                    return resultA
                }
                return resultB
            },
            revealHandler: { _ in }
        )

        let firstOpen = Task { @MainActor in await service.open(folderA) }
        let deadline = ContinuousClock.now + .seconds(2)
        while await !flag.hasStarted() {
            if ContinuousClock.now > deadline {
                Issue.record("first scan never started")
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        await service.open(folderB)
        await firstOpen.value

        #expect(await !flag.hasCompletedA())
        #expect(service.root.path == folderB.path)
        guard case .ready(let nodes) = service.nodes else {
            Issue.record("space map did not become ready for the second folder")
            return
        }
        #expect(nodes.count == 1)
        #expect(nodes.first?.name == "from-B")
    }

    @Test func revealForwardsToTheHandler() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        final class Box: @unchecked Sendable {
            var revealed: URL?
        }
        let box = Box()
        let service = LiveSpaceMapService(
            root: sandbox.root,
            scanOverride: { _, _ in
                StorageScanResult(
                    rootURL: sandbox.root,
                    entries: [],
                    totalAllocatedSize: 0,
                    fileCount: 0,
                    directoryCount: 0,
                    inaccessibleCount: 0,
                    skippedCount: 0
                )
            },
            revealHandler: { box.revealed = $0 }
        )
        let target = sandbox.root.appendingPathComponent("thing")
        service.reveal(target)
        #expect(box.revealed == target)
    }
}
