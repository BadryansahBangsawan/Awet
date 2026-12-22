import Foundation
import Testing
@testable import AwetIsland

final class FakeDownloads: DownloadSource, @unchecked Sendable {
    var answer: DownloadScan = .items([])
    private(set) var scans = 0
    private(set) weak var token: AnyObject?
    var changed: (@Sendable () -> Void)?
    func scan() async -> DownloadScan {
        scans += 1
        return answer
    }
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        self.changed = changed
        let made = NSObject()
        token = made
        return made
    }
}

private func item(_ name: String, _ bytes: Int64, running: Bool = true) -> DownloadItem {
    DownloadItem(url: URL(fileURLWithPath: "/demo/\(name)"), name: name, bytes: bytes, added: .distantPast, isRunning: running)
}

@MainActor
struct DownloadTests {
    @Test func looksAgainOnlyWhileSomethingRuns() async {
        let source = FakeDownloads(), downloads = DownloadsModel(source: source, pause: .milliseconds(5))
        downloads.start()
        await until { downloads.scan != nil }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(source.scans == 1)
        source.answer = .items([item("a", 10)])
        source.changed?()
        await until { source.scans > 4 }
        #expect(source.scans > 4)
        downloads.stop()
        #expect(source.token == nil)
        try? await Task.sleep(for: .milliseconds(20))
        let after = source.scans
        try? await Task.sleep(for: .milliseconds(60))
        #expect(source.scans == after)
    }

    @Test func speedIsBytesOverTime() {
        var meter = DownloadMeter()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        meter.read([item("a", 1000)], at: start)
        #expect(meter.speed(item("a", 1000)) == 0)
        meter.read([item("a", 5000)], at: start + 2)
        #expect(meter.speed(item("a", 5000)) == 2000)
        // A second event at once does not make it jump.
        meter.read([item("a", 9000)], at: start + 2.1)
        #expect(meter.total == 2000)
        meter.read([item("a", 5000)], at: start + 4)
        #expect(meter.total == 0)
        meter.read([item("a", 9000, running: false)], at: start + 5)
        #expect(meter.total == 0)
    }

    /// The marks that Safari, Chrome and Firefox leave, in a folder made for this test.
    @Test func readsTheBrowsersPartialFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        let safari = folder.appendingPathComponent("film.mov.download")
        try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ count: Int, _ path: String) throws { try Data(count: count).write(to: folder.appendingPathComponent(path)) }
        try write(400, "film.mov.download/film.mov")
        let note = try PropertyListSerialization.data(fromPropertyList: ["DownloadEntryProgressTotalToLoad": 1600], format: .xml, options: 0)
        try note.write(to: safari.appendingPathComponent("Info.plist"))
        try write(70, "app.dmg.crdownload")
        try write(30, "x9.zip.part")
        try write(0, "data.zip")
        try write(20, "selesai.pdf")
        try write(5, ".rahasia")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Foto"), withIntermediateDirectories: true)

        guard case .items(let items) = DownloadFolder.scan(folder) else { return #expect(Bool(false), "no items") }
        let running = Dictionary(uniqueKeysWithValues: items.filter(\.isRunning).map { ($0.name, $0) })
        #expect(Set(running.keys) == ["film.mov", "app.dmg", "x9.zip"])
        #expect(running["film.mov"]?.bytes == 400)
        #expect(running["film.mov"]?.share == 0.25)
        #expect(running["app.dmg"]?.bytes == 70 && running["app.dmg"]?.share == nil)
        #expect(Set(items.filter { !$0.isRunning }.map(\.name)) == ["selesai.pdf", "Foto"])
        #expect(items.first { $0.name == "Foto" }?.bytes == nil)
    }

    @Test func aMissingFolderIsSaid() {
        #expect(DownloadFolder.scan(URL(fileURLWithPath: "/demo/tidak-ada")) == .missing)
    }

    @Test func aFolderWithoutPermissionIsSaid() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(DownloadFolder.scan(folder) == .denied)
    }

    @Test func theFolderTellsWhenAFileArrives() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = DownloadsModel(source: DownloadFolder(folder: folder))
        downloads.start()
        await until { downloads.scan == .items([]) }
        try Data(count: 3).write(to: folder.appendingPathComponent("baru.txt"))
        await until { downloads.scan != .items([]) }
        guard case .items(let items) = downloads.scan else { return #expect(Bool(false), "no items") }
        #expect(items.map(\.name) == ["baru.txt"])
        downloads.stop()
    }
}
