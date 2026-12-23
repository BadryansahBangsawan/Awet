import AwetCore
import Foundation
import Testing
@testable import AwetSetups

@MainActor
struct ListTests {
    let bench = Bench()

    @Test func `setups can be made, edited, copied, ordered, deleted and brought back, and survive a restart`() async {
        defer { bench.clean() }
        var coding = bench.save("Ngoding", [bench.app("test.editor")]) { $0.triggers = [SetupTrigger(kind: .wifi(name: "Kantor"))] }
        let study = bench.save("Kuliah")
        coding.name = "Kerja"
        #expect(bench.service.save(coding))
        #expect(bench.service.setups.map(\.name) == ["Kerja", "Kuliah"])

        let copy = bench.service.duplicate(coding.id)
        #expect(bench.service.setups.map(\.name) == ["Kerja", "Kerja salinan", "Kuliah"])
        #expect(copy?.triggers.isEmpty == true, "a copy must not start at the same moment")
        #expect(copy?.items.first?.id != coding.items.first?.id)

        bench.service.move(study.id, to: 0)
        #expect(bench.service.setups.map(\.name) == ["Kuliah", "Kerja", "Kerja salinan"])

        await bench.service.delete(coding.id)
        #expect(bench.service.deleted?.id == coding.id)
        #expect(bench.again().setups.map(\.name) == ["Kuliah", "Kerja salinan"])
        bench.service.undoDelete()
        #expect(bench.service.setups.map(\.name) == ["Kuliah", "Kerja", "Kerja salinan"])
        #expect(bench.again().setups == bench.service.setups)
    }

    @Test func `a damaged file gives back the copy from before and keeps the damaged one`() throws {
        defer { bench.clean() }
        bench.save("Ngoding")
        bench.save("Kuliah")
        let file = bench.folder.appendingPathComponent("setups.json")
        try Data("{\"version\":1,\"bo".utf8).write(to: file)
        let after = bench.again()
        #expect(after.setups.map(\.name) == ["Ngoding"])
        #expect(after.lastError != nil)
        after.save(WorkSetup(name: "Baru"))
        #expect(bench.again().setups.map(\.name) == ["Ngoding", "Baru"])
        #expect(FileManager.default.fileExists(atPath: bench.folder.appendingPathComponent("setups.damaged.json").path))
    }

    @Test func `one unreadable setup does not take the others with it`() throws {
        defer { bench.clean() }
        bench.save("Ngoding")
        bench.save("Kuliah")
        let file = bench.folder.appendingPathComponent("setups.json")
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"name\" : \"Ngoding\"", with: "\"name\" : 5")
        try Data(text.utf8).write(to: file)
        #expect(bench.again().setups.map(\.name) == ["Kuliah"])
    }

    @Test func `a file from a newer Awet is left alone`() throws {
        defer { bench.clean() }
        bench.save("Ngoding")
        let file = bench.folder.appendingPathComponent("setups.json")
        let newer = Data("{\"version\":2,\"body\":{\"other\":true}}".utf8)
        try newer.write(to: file)
        let after = bench.again()
        #expect(!after.save(WorkSetup(name: "Baru")))
        #expect(after.lastError != nil)
        #expect(try Data(contentsOf: file) == newer)
    }

    @Test func `a setup that cannot be stored is not shown as saved`() throws {
        defer { bench.clean() }
        try Data().write(to: bench.folder)
        #expect(!bench.service.save(WorkSetup(name: "Ngoding")))
        #expect(bench.service.setups.isEmpty)
        #expect(bench.service.lastError != nil)
    }

    // MARK: Files

    @Test func `a setup goes through a file with new ids, a neutral home and nothing that starts by itself`() throws {
        defer { bench.clean() }
        let command = SetupItem(.command(text: "bun dev", folder: "/Users/tes/toko", terminal: nil))
        let setup = bench.save("Ngoding", [command]) {
            $0.triggers = [SetupTrigger(kind: .schedule(days: [1], minute: 540), start: .atOnce)]
            $0.automaticMayClose = true
            $0.layouts = [WindowLayout(displays: [], places: [WindowPlace(app: AppReference(bundleID: "a", name: "A"), title: "rahasia.txt", displayID: "x", frame: .zero)])]
        }
        let data = try bench.service.exportFile(setup.id)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("/Users/tes") && !text.contains("rahasia"))
        let other = try bench.service.importFile(data)
        #expect(other.id != setup.id && other.items[0].id != command.id)
        #expect(other.items[0].content == .command(text: "bun dev", folder: "~/toko", terminal: nil))
        #expect(other.origin == .file(approved: false) && !other.automaticMayClose && other.triggers[0].start == .offer)
        #expect(bench.service.setups.count == 2)
    }

    @Test(arguments: [
        ("{\"format\":\"awet-setup\",\"version\":2,\"anything\":1}", SetupFileError.newerVersion),
        ("{\"format\":\"awet-setup\",\"version\":1}", .unreadable), ("{\"format\":\"awet-setup\",\"version\":0}", .unreadable),
        ("{\"name\":\"x\"}", .notASetup), ("halo", .notASetup), ("", .notASetup),
    ])
    func `other files are refused with the reason`(content: String, error: SetupFileError) {
        #expect(throws: error) { try bench.service.importFile(Data(content.utf8)) }
        #expect(bench.service.setups.isEmpty)
    }

    @Test func `a good file that cannot be stored says why`() throws {
        defer { bench.clean() }
        let data = try SetupExchange.export(WorkSetup(name: "Ngoding"), home: "/Users/tes")
        try Data().write(to: bench.folder)
        #expect(throws: SetupFileError.notStored(t("Setup-nya gagal disimpan. Cek ruang disk, terus coba lagi."))) {
            try bench.service.importFile(data)
        }
        bench.service.clearError()
        #expect(bench.service.lastError == nil)
    }

    @Test func `undo is over once it is forgotten`() async {
        defer { bench.clean() }
        let setup = bench.save("Ngoding")
        await bench.service.delete(setup.id)
        bench.service.forgetDeleted()
        #expect(bench.service.deleted == nil)
        bench.service.undoDelete()
        #expect(bench.service.setups.isEmpty)
    }

    // MARK: Recording and templates

    @Test func `recording takes apps, Finder folders, tabs from browsers that allow it, and window places`() async {
        defer { bench.clean() }
        bench.mac.install("com.apple.Safari", running: true)
        bench.mac.install("com.google.Chrome", running: true)
        bench.mac.install("test.menubar", running: true, dock: false)
        bench.mac.openTabs = ["com.apple.Safari": ["https://contoh.com/a", "about:blank", "https://contoh.com/a"]]
        bench.mac.folders = ["/Users/tes/Kerja"]
        let safari = bench.mac.pid("com.apple.Safari")
        bench.mac.frames[safari] = [("Contoh", CGRect(x: 10, y: 40, width: 700, height: 500))]
        let found = await bench.service.record(asking: false)
        #expect(found.items.map(\.title) == ["Safari", "Chrome", "Kerja", "contoh.com/a"])
        #expect(found.items[2].content == .folder(path: "~/Kerja"))
        #expect(found.unreadable.map(\.bundleID) == ["com.google.Chrome"])
        #expect(found.layout?.places.map(\.frame) == [CGRect(x: 10, y: 40, width: 700, height: 500)])

        bench.desk.granted = []
        bench.service.refreshPermissions()
        #expect(await bench.service.record(asking: false).layout == nil)
    }

    @Test func `templates offer installed apps only`() async {
        defer { bench.clean() }
        bench.mac.install("us.zoom.xos")
        let found = await bench.service.templates()
        #expect(found.map(\.name) == ["Ngoding", "Kuliah", "Bengkel", "Meeting"])
        #expect(found[0].items.map(\.title) == ["Terminal", "Browser"])
        #expect(found[3].items.map(\.title) == ["Xos"])
        #expect(bench.service.setups.isEmpty)
    }
}
