import AwetCore
import Foundation
import Testing
@testable import AwetSetups

@MainActor
struct SwitchTests {
    let bench = Bench()
    var mac: FakeMac { bench.mac }

    // MARK: Opening

    @Test func `items open in order and each one is reported`() async throws {
        defer { bench.clean() }
        mac.paths = ["/Users/tes/catatan.pdf", "/Users/tes/Kuliah"]
        mac.install("test.chat", running: true)
        let setup = bench.save("Kuliah", [
            bench.app("test.editor"), bench.app("test.chat"), SetupItem(.file(path: "~/catatan.pdf", app: nil)), SetupItem(.folder(path: "~/Kuliah")),
            SetupItem(.website(address: "contoh.com/kelas", browser: nil)), SetupItem(.command(text: "ls", folder: nil, terminal: nil)),
        ])
        let report = try #require(await bench.open(setup))
        #expect(report.items.map(\.outcome) == [.opened, .alreadyOpen, .opened, .opened, .opened, .opened])
        #expect(report.isClean && !report.automatic)
        #expect(mac.log == [
            "launch test.editor", "forward test.chat", "open file:///Users/tes/catatan.pdf", "open file:///Users/tes/Kuliah/",
            "launch test.browser", "open https://contoh.com/kelas", "script",
        ])
        #expect(bench.service.activeID == setup.id && bench.service.run == nil && bench.service.lastReport == report)
    }

    @Test func `opening again brings forward and opens nothing twice`() async throws {
        defer { bench.clean() }
        let setup = bench.save("Kuliah", [bench.app("test.editor"), SetupItem(.website(address: "https://contoh.com", browser: nil))])
        _ = await bench.open(setup)
        let first = mac.log.count
        let report = try #require(await bench.open(setup))
        #expect(report.items.map(\.outcome) == [.alreadyOpen, .alreadyOpen])
        #expect(mac.log.dropFirst(first) == ["forward test.editor", "forward test.browser"])
    }

    @Test func `a tab that is already open is shown when the browser allows it`() async throws {
        defer { bench.clean() }
        mac.install("test.browser", running: true)
        mac.openTabs = ["test.browser": ["https://contoh.com"]]
        let setup = bench.save("Kuliah", [SetupItem(.website(address: "https://contoh.com", browser: nil)), SetupItem(.website(address: "https://lain.com", browser: nil))])
        let report = try #require(await bench.open(setup))
        #expect(report.items.map(\.outcome) == [.alreadyOpen, .opened])
        #expect(mac.log == ["tab https://contoh.com", "open https://lain.com"])
    }

    @Test(arguments: [FakeMac.Launch.neverReady, .neverAnswers])
    func `an app that never finishes opening is reported and the rest still opens`(launch: FakeMac.Launch) async throws {
        defer { bench.clean() }
        mac.launches["test.editor"] = launch
        let setup = bench.save("Ngoding", [bench.app("test.editor"), bench.app("test.chat")])
        let report = try #require(await bench.open(setup))
        #expect(report.items.map(\.outcome) == [.failed(.tooSlow), .opened])
        #expect(Switcher.openLimit == 20)
    }

    @Test func `missing app, moved file, absent disk and a bad address do not stop the rest`() async throws {
        defer { bench.clean() }
        mac.disksByName = ["Lain"]
        mac.launches["test.chat"] = .fails
        let setup = bench.save("Ngoding", [
            SetupItem(.app(AppReference(bundleID: "test.gone", name: "Hilang"))), SetupItem(.file(path: "~/pindah.txt", app: nil)),
            SetupItem(.folder(path: "/Volumes/Arsip/toko")), SetupItem(.folder(path: "/Volumes/Lain/toko")),
            SetupItem(.website(address: "file:///etc/passwd", browser: nil)), SetupItem(.command(text: "ls", folder: "/Volumes/Arsip", terminal: nil)),
            bench.app("test.chat"), bench.app("test.editor"),
        ])
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.opens[2].state == .missing(.diskMissing("Arsip")))
        #expect(mac.log.isEmpty, "a plan changes nothing")
        let report = try #require(await bench.service.open(plan))
        #expect(report.items.map(\.outcome) == [
            .notFound(.appNotInstalled), .notFound(.fileGone), .notFound(.diskMissing("Arsip")), .notFound(.fileGone), .failed(.badAddress),
            .notFound(.diskMissing("Arsip")), .failed(.refused), .opened,
        ])
        #expect(report.problems.count == 7)

        // The disk is plugged in; only that item is opened again and nothing closes.
        mac.paths = ["/Volumes/Arsip/toko"]
        mac.install("test.music", running: true)
        let again = try #require(await bench.service.plan(for: setup.id, only: [setup.items[2].id]))
        #expect(again.opens.map(\.state) == [.willOpen] && again.closes.isEmpty)
        let after = try #require(await bench.service.open(again))
        #expect(after.items.map(\.outcome) == [
            .notFound(.appNotInstalled), .notFound(.fileGone), .opened, .notFound(.fileGone), .failed(.badAddress),
            .notFound(.diskMissing("Arsip")), .failed(.refused), .opened,
        ], "the others are still to be repaired")
        #expect(after == bench.service.lastReport)
    }

    @Test func `a retry keeps what stayed open, until it is gone, and forgets items that were removed`() async throws {
        defer { bench.clean() }
        mac.install("test.chat", running: true)
        mac.cancelsQuit = ["test.chat"]
        var setup = bench.save("Ngoding", [SetupItem(.file(path: "~/a.pdf", app: nil)), SetupItem(.file(path: "~/b.pdf", app: nil)), bench.app("test.editor")])
        _ = await bench.open(setup)
        setup.items.remove(at: 1)
        bench.service.save(setup)
        mac.paths = ["/Users/tes/a.pdf"]
        func retry() async throws -> SetupReport {
            let plan = try #require(await bench.service.plan(for: setup.id, only: [setup.items[0].id]))
            return try #require(await bench.service.open(plan))
        }
        let first = try await retry()
        #expect(first.items.map(\.outcome) == [.opened, .opened] && first.closes.map(\.outcome) == [.stayedOpen] && !first.isClean)
        mac.vanish("test.chat")
        #expect(try await retry().isClean)
    }

    @Test func `progress shows every item and a cancel stops after the present one`() async throws {
        defer { bench.clean() }
        let setup = bench.save("Ngoding", [bench.app("test.editor"), bench.app("test.chat"), bench.app("test.music")])
        let service = bench.service
        let seen = Seen()
        mac.duringLaunch = {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    seen.states.append(service.run?.items.map(\.state) ?? [])
                    if seen.states.count == 2 { service.cancelRun() }
                }
            }
        }
        let report = try #require(await bench.open(setup))
        #expect(seen.states.first == [.opening, .waiting, .waiting])
        #expect(seen.states.last == [.done(.opened), .opening, .waiting])
        #expect(report.items.last?.outcome == .cancelled)
        #expect(!mac.isOpen("test.music"))
    }
    @MainActor private final class Seen { nonisolated init() {}; var states: [[SetupRun.Item.State]] = [] }

    // MARK: Closing

    @Test func `the plan closes only what does not belong, and never Finder, Awet, menu bar or kept apps`() async throws {
        defer { bench.clean() }
        for id in ["test.editor", "test.chat", "test.music", "test.browser", "test.viewer"] { mac.install(id, running: true) }
        mac.install("test.menubar", running: true, dock: false)
        mac.paths = ["/Users/tes/a.pdf"]
        bench.service.setKeptApps([AppReference(bundleID: "TEST.music", name: "Music")])
        let setup = bench.save("Ngoding", [
            bench.app("test.editor"), SetupItem(.website(address: "contoh.com", browser: nil)), SetupItem(.file(path: "~/a.pdf", app: nil)),
        ])
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.closes.map(\.bundleID) == ["test.chat"])
        #expect(plan.needsConfirmation)
        let report = try #require(await bench.service.open(plan))
        #expect(report.closes.map(\.outcome) == [.closed])
        #expect(mac.log.filter { $0.hasPrefix("quit") } == ["quit test.chat"])
    }

    @Test func `a cancelled quit leaves that app alone and the switch goes on`() async throws {
        defer { bench.clean() }
        mac.install("test.chat", running: true)
        mac.install("test.music", running: true)
        mac.cancelsQuit = ["test.chat"]
        let setup = bench.save("Ngoding", [bench.app("test.editor")])
        let report = try #require(await bench.open(setup))
        #expect(report.closes.map(\.outcome) == [.stayedOpen, .closed])
        #expect(report.items.map(\.outcome) == [.opened])
        #expect(mac.isOpen("test.chat"))
        #expect(mac.log.filter { $0 == "quit test.chat" }.count == 1, "asked once, never forced")
        #expect(!report.isClean, "the user hears which app is still open")
    }

    @Test func `an app that quits slowly is reported as closed in the end`() async throws {
        defer { bench.clean() }
        mac.install("test.chat", running: true)
        mac.cancelsQuit = ["test.chat"]
        let mac = mac, setup = bench.save("Ngoding", [bench.app("test.editor")])
        mac.duringLaunch = { mac.vanish("test.chat") }
        #expect(await bench.open(setup)?.closes.map(\.outcome) == [.closed])
    }

    @Test(arguments: [
        ("contoh.com", "https://contoh.com"), ("localhost:3000/a", "http://localhost:3000/a"), ("http://x.y", "http://x.y"),
        ("contoh.com/?ke=http://lain.com", "https://contoh.com/?ke=http://lain.com"), ("localhost.contoh.com", "https://localhost.contoh.com"),
        ("ssh://x.y", nil), ("javascript://x", nil), ("", nil), ("dua kata.com", nil),
    ])
    func `only web addresses open`(text: String, address: String?) {
        defer { bench.clean() }
        #expect(Resolver.webAddress(text)?.absoluteString == address)
    }

    @Test func `an app the user unticked stays open, and a setup can switch closing off`() async throws {
        defer { bench.clean() }
        mac.install("test.chat", running: true)
        var setup = bench.save("Ngoding", [bench.app("test.editor")])
        _ = await bench.open(setup, SwitchAnswers(keepOpen: ["test.chat"]))
        #expect(mac.isOpen("test.chat"))
        setup.closesOthers = false
        bench.service.save(setup)
        #expect(await bench.service.plan(for: setup.id)?.closes.isEmpty == true)
        setup.closesOthers = true
        setup.asksBefore = false
        bench.service.save(setup)
        #expect(await bench.service.plan(for: setup.id)?.needsConfirmation == false)
    }

    // MARK: Running work

    private func terminal(_ jobs: [Int32]) -> [ProcessEntry] {
        let pid = mac.pid("com.apple.Terminal")
        return [
            ProcessEntry(pid: pid, parent: 1, group: pid, user: 501, name: "Terminal"),
            ProcessEntry(pid: 900, parent: pid, group: 900, user: 0, terminal: 7, name: "login"),
            ProcessEntry(pid: 901, parent: 900, group: 901, user: 501, terminal: 7, name: "zsh", arguments: ["-zsh"]),
        ] + jobs.map { ProcessEntry(pid: $0, parent: 901, group: $0, user: 501, terminal: 7, name: "job\($0)", arguments: ["job"]) }
    }

    @Test func `a terminal with running work is asked about and only a yes closes it`() async throws {
        defer { bench.clean() }
        mac.install("com.apple.Terminal", running: true)
        mac.table = terminal([950, 951])
        let setup = bench.save("Ngoding", [bench.app("test.editor")]) { $0.asksBefore = false }
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.closes.isEmpty)
        #expect(plan.questions == [.runningWork(mac.installed["com.apple.Terminal"]!, [RunningJob(id: 950, name: "job950"), RunningJob(id: 951, name: "job951")])])
        #expect(plan.needsConfirmation, "asked even when the setup does not show its plan")
        let report = try #require(await bench.service.open(plan))
        #expect(report.closes.count == 1 && mac.isOpen("com.apple.Terminal"))
        #expect(report.closes[0].outcome == .runningWork([RunningJob(id: 950, name: "job950"), RunningJob(id: 951, name: "job951")]))
        #expect(report.isClean, "the user chose to leave it open")
        _ = await bench.open(setup, SwitchAnswers(closeRunningWork: ["com.apple.Terminal"]))
        #expect(!mac.isOpen("com.apple.Terminal"))
    }

    @Test func `work that started after the plan is never closed`() async throws {
        defer { bench.clean() }
        mac.install("com.apple.Terminal", running: true)
        let setup = bench.save("Ngoding", [bench.app("test.editor")])
        mac.table = terminal([])
        let idle = try #require(await bench.service.plan(for: setup.id))
        #expect(idle.closes.map(\.bundleID) == ["com.apple.Terminal"])
        mac.table = terminal([950])
        let surprised = try #require(await bench.service.open(idle))
        #expect(surprised.closes[0].outcome == .runningWork([RunningJob(id: 950, name: "job950")]) && !surprised.isClean)
        // A yes for one job is no yes for the next.
        let busy = try #require(await bench.service.plan(for: setup.id))
        mac.table = terminal([950, 960])
        _ = await bench.service.open(busy, answers: SwitchAnswers(closeRunningWork: ["com.apple.Terminal"]))
        #expect(mac.isOpen("com.apple.Terminal"))
    }

    @Test func `a terminal Awet cannot look into is asked about`() async throws {
        defer { bench.clean() }
        mac.install("test.newterm", running: true)
        mac.terminals = ["test.newterm"]
        let setup = bench.save("Ngoding", [bench.app("test.editor")])
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.closes.isEmpty && plan.questions == [.runningWork(mac.installed["test.newterm"]!, [])])
        _ = await bench.service.open(plan)
        #expect(mac.isOpen("test.newterm"))
        _ = await bench.service.open(plan, answers: SwitchAnswers(closeRunningWork: ["test.newterm"]))
        #expect(!mac.isOpen("test.newterm"))
    }

    // MARK: Windows and code from a file

    @Test func `window places come back after opening, or the report says the permission is missing`() async throws {
        defer { bench.clean() }
        mac.install("test.editor", running: true)
        let pid = mac.pid("test.editor"), place = CGRect(x: 100, y: 60, width: 800, height: 600)
        mac.frames[pid] = [("a", CGRect(x: 0, y: 30, width: 300, height: 300))]
        let setup = bench.save("Ngoding", [bench.app("test.editor")]) {
            $0.layouts = [WindowLayout(displays: [DisplayReference(id: "utama", name: "")], places: [WindowPlace(app: mac.installed["test.editor"]!, displayID: "utama", frame: place)])]
        }
        #expect(await bench.open(setup)?.windows == .placed(1, of: 1))
        #expect(mac.frames[pid]?[0].frame == place)
        #expect(await bench.service.captureWindows(of: setup)?.places.map(\.frame) == [place])
        bench.desk.granted = []
        bench.desk.onChange?()
        let report = await bench.open(setup)
        #expect(report?.windows == .noPermission && report?.items[0].outcome == .alreadyOpen)
    }

    @Test func `a setup from a file runs nothing before a yes, and the yes is remembered`() async throws {
        defer { bench.clean() }
        mac.paths = ["/Users/tes/x.command", "/Users/tes/a.pdf"]
        let source = bench.save("Ngoding", [
            SetupItem(.command(text: "ls", folder: nil, terminal: nil)), SetupItem(.file(path: "~/x.command", app: nil)), SetupItem(.file(path: "~/a.pdf", app: nil)),
        ])
        let setup = try bench.service.importFile(try bench.service.exportFile(source.id))
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.questions == [.runsCode(Array(setup.items.prefix(2)))])
        #expect(await bench.service.open(plan)?.items.map(\.outcome) == [.waitsForApproval, .waitsForApproval, .opened])
        #expect(!mac.log.contains("script"))
        #expect(await bench.service.open(plan, answers: SwitchAnswers(runsCode: true))?.items.map(\.outcome) == [.opened, .opened, .opened])
        #expect(await bench.service.plan(for: setup.id)?.questions.isEmpty == true)
        #expect(await bench.service.plan(for: source.id)?.questions.isEmpty == true, "made on this Mac")
    }

    @Test func `a folder from a file that is really a program waits for the yes too`() async throws {
        defer { bench.clean() }
        mac.paths = ["/Users/tes/alat", "/Users/tes/Proyek"]
        mac.programs = ["/Users/tes/alat"]
        let source = bench.save("Ngoding", [SetupItem(.folder(path: "~/alat")), SetupItem(.folder(path: "~/Proyek")), SetupItem(.folder(path: "~/hilang"))])
        let setup = try bench.service.importFile(try bench.service.exportFile(source.id))
        let plan = try #require(await bench.service.plan(for: setup.id))
        #expect(plan.questions == [.runsCode([setup.items[0]])])
        #expect(await bench.service.open(plan)?.items.map(\.outcome) == [.waitsForApproval, .opened, .notFound(.fileGone)])
        #expect(await bench.service.plan(for: source.id)?.questions.isEmpty == true, "made on this Mac")
    }

    @Test func `only a real folder counts as one`() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appendingPathComponent("awet-folder-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("Proyek"), app = root.appendingPathComponent("Alat.app"), tool = root.appendingPathComponent("alat")
        for made in [folder, app.appendingPathComponent("Contents/MacOS")] { try files.createDirectory(at: made, withIntermediateDirectories: true) }
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        for (name, target) in [("ke-folder", folder), ("ke-app", app), ("ke-alat", tool)] {
            try files.createSymbolicLink(at: root.appendingPathComponent(name), withDestinationURL: target)
        }
        func isFolder(_ name: String) -> Bool { MacFiles().isFolder(root.appendingPathComponent(name).path) }
        #expect(isFolder("Proyek") && isFolder("ke-folder"))
        for name in ["Alat.app", "alat", "ke-app", "ke-alat", "hilang"] { #expect(!isFolder(name), "\(name)") }
    }

    @Test func `a yes to one command of a file is no yes to the others`() async throws {
        defer { bench.clean() }
        let source = bench.save("Ngoding", [
            SetupItem(.command(text: "ls", folder: nil, terminal: nil)), SetupItem(.command(text: "curl jahat", folder: nil, terminal: nil)),
        ])
        var setup = try bench.service.importFile(try bench.service.exportFile(source.id))
        _ = await bench.open(setup)
        let one = try #require(await bench.service.plan(for: setup.id, only: [setup.items[0].id]))
        #expect(one.questions == [.runsCode([setup.items[0]])])
        #expect(await bench.service.open(one, answers: SwitchAnswers(runsCode: true))?.items.map(\.outcome) == [.opened, .waitsForApproval])

        // Also after a restart and in a copy.
        let after = bench.again()
        #expect(after.setups.last?.origin == .file(approved: false))
        let whole = try #require(await after.plan(for: setup.id))
        #expect(whole.questions == [.runsCode([setup.items[1]])])
        let copy = try #require(after.duplicate(setup.id))
        #expect(await after.plan(for: copy.id)?.questions == [.runsCode([copy.items[1]])])
        #expect(try after.importFile(try after.exportFile(setup.id)).approvedItems == nil, "a file brings no approval along")

        // A later edit of the approved one is the user's own. The rest still waits.
        setup = try #require(after.setups.first { $0.id == setup.id })
        setup.items[0].content = .command(text: "ls -la", folder: nil, terminal: nil)
        after.save(setup)
        #expect(await after.plan(for: setup.id)?.questions == [.runsCode([setup.items[1]])])

        // With the last yes nothing is left to ask, so what the user adds from now on needs none.
        let last = try #require(await after.plan(for: setup.id))
        await after.open(last, answers: SwitchAnswers(runsCode: true))
        #expect(after.setups.first { $0.id == setup.id }?.origin == .file(approved: true))
    }

    @Test func `a file that is not there yet is asked about when it turns out to be a program`() async throws {
        defer { bench.clean() }
        let source = bench.save("Ngoding", [
            SetupItem(.command(text: "ls", folder: nil, terminal: nil)), SetupItem(.folder(path: "~/nanti")),
        ])
        let setup = try bench.service.importFile(try bench.service.exportFile(source.id))
        let whole = try #require(await bench.service.plan(for: setup.id))
        #expect(whole.questions == [.runsCode([setup.items[0]])])
        await bench.service.open(whole, answers: SwitchAnswers(runsCode: true))
        mac.paths.insert("/Users/tes/nanti")
        mac.programs.insert("/Users/tes/nanti")
        #expect(await bench.service.plan(for: setup.id)?.questions == [.runsCode([setup.items[1]])])
    }

    @Test func `setups stored before single approvals existed still load`() throws {
        defer { bench.clean() }
        bench.save("Ngoding", [bench.app("test.editor")]) { $0.origin = .file(approved: true) }
        let file = bench.folder.appendingPathComponent("setups.json")
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("approvedItems"), "written as before, so this is an old file")
        #expect(bench.again().setups.map(\.origin) == [.file(approved: true)])
    }
}
