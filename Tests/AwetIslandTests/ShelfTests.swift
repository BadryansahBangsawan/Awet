import Foundation
import Testing
@testable import AwetIsland

/// Real files, in a folder made for each test.
@MainActor
final class ShelfTests {
    private let folder: URL
    private let saved: SavedFile

    init() throws {
        // The temporary folder is a link; a bookmark answers with the real path.
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("awet-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        saved = SavedFile(folder.appendingPathComponent("rak.json"))
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func make(_ name: String) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: file)
        return file
    }
    private func names(_ shelf: ShelfModel) -> [String] { shelf.files.map(\.url.lastPathComponent) }

    @Test func keepsTheWayAndNeverTouchesTheFile() async throws {
        let a = try make("a.txt"), b = try make("b.txt")
        let shelf = ShelfModel(saved: saved)
        shelf.add([a])
        shelf.add([b, a])
        await until { shelf.files.count == 2 }
        #expect(names(shelf) == ["b.txt", "a.txt"])
        shelf.remove(shelf.files[0])
        await until { shelf.files.count == 1 }
        shelf.clear()
        await until { shelf.files.isEmpty }
        #expect(try Data(contentsOf: a) == Data("a.txt".utf8) && FileManager.default.fileExists(atPath: b.path))
    }

    @Test func comesBackAfterARestartAndFollowsAFileThatMoved() async throws {
        let a = try make("a.txt"), b = try make("b.txt")
        let first = ShelfModel(saved: saved)
        first.add([a, b])
        await until { first.files.count == 2 }
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.moveItem(at: a, to: folder.appendingPathComponent("nama baru.txt"))
        try FileManager.default.removeItem(at: b)
        let second = ShelfModel(saved: saved)
        #expect(second.files.isEmpty)
        second.start()
        await until { second.isLoaded }
        #expect(names(second) == ["nama baru.txt", "b.txt"])
        #expect(second.files.map(\.isMissing) == [false, true])
        #expect(second.usable.count == 1)
    }

    @Test func aDropBeforeLoadingKeepsWhatWasThere() async throws {
        let a = try make("a.txt"), b = try make("b.txt")
        let first = ShelfModel(saved: saved)
        first.add([a])
        await until { first.files.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        let second = ShelfModel(saved: saved)
        second.add([b])
        await until { second.files.count == 2 }
        #expect(names(second) == ["b.txt", "a.txt"])
    }

    @Test func neverAsksForAMove() {
        #expect(IslandHost.answer(to: [.move, .copy, .link]) == .link)
        #expect(IslandHost.answer(to: [.move, .copy]) == .copy)
        #expect(IslandHost.answer(to: .move) == [])
    }

    @Test func filesNearTheIslandOpenTheShelfOnlyWhenItIsOn() async throws {
        let off = testIsland([.battery])
        off.files(.near)
        #expect(!off.stage.isOpen)
        let island = testIsland([.battery, .files])
        island.files(.near)
        #expect(island.stage == .open(.page(.files)) && island.models.shelf.isInviting)
        island.files(.dropped([try make("a.txt")]))
        #expect(!island.models.shelf.isInviting)
        await until { island.models.shelf.files.count == 1 }
        #expect(island.models.shelf.files.count == 1)
    }
}
