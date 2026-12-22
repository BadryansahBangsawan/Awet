import AppKit
import Testing
@testable import AwetIsland

/// Each test writes in a folder of its own.
@MainActor
final class NoteTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
    private var place: URL { folder.appendingPathComponent("Awet/catatan.txt") }
    private var onDisk: String? { try? String(contentsOf: place, encoding: .utf8) }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open(pause: Duration = .milliseconds(10)) async -> NoteModel {
        let note = NoteModel(file: SavedFile(place), pause: pause)
        note.start()
        await until { note.state != .loading }
        return note
    }

    @Test func savesByItselfAndComesBack() async {
        let note = await open()
        #expect(note.state == .ready && note.text.isEmpty)
        note.write("satu")
        note.write("satu dua")
        await until { self.onDisk == "satu dua" }
        #expect(onDisk == "satu dua")
        #expect(await open().text == "satu dua")
    }

    @Test func closingThePageSavesAtOnce() async {
        let note = await open(pause: .seconds(60))
        note.write("penting")
        note.stop()
        await until { self.onDisk == "penting" }
        #expect(onDisk == "penting")
        // Opened again at once: the file is read after it was written.
        note.write("penting sekali")
        note.stop()
        note.start()
        await until { self.onDisk == "penting sekali" }
        #expect(note.text == "penting sekali")
    }

    @Test func quittingSavesBeforeTheAppIsGone() async {
        let note = await open(pause: .seconds(60))
        note.write("kata terakhir")
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        #expect(onDisk == "kata terakhir")
    }

    @Test func aFileThatCannotBeReadIsNotWrittenOver() async throws {
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let odd = Data([0xFF, 0xFE, 0xC3, 0x28])
        try odd.write(to: place)
        let note = await open()
        #expect(note.state == .unreadable)
        note.write("baru")
        note.stop()
        try await Task.sleep(for: .milliseconds(40))
        #expect(try Data(contentsOf: place) == odd)
    }

    @Test func aSaveThatFailsIsSaidAndTheWordsStay() async throws {
        let note = await open()
        // A file where the folder should be.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("Awet"))
        note.write("jangan hilang")
        await until { note.isUnsaved }
        #expect(note.isUnsaved)
        note.stop()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Awet"))
        note.start()
        await until { !note.isUnsaved }
        #expect(note.text == "jangan hilang" && onDisk == "jangan hilang")
    }
}
