import AppKit
import AwetCore
import Foundation
import Testing
@testable import AwetSetups

/// The real adapters on real test apps. Runs only when AWET_SETUPS_LIVE names a folder with "Awet Tes <kind>.app"
/// (com.awet.tes.plain, .unsaved, .slow, .term), because it opens windows on the desktop. Every other app stays invisible
/// to it, so it can never be closed or moved.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AWET_SETUPS_LIVE"] != nil))
struct LiveTests {
    let apps = URL(fileURLWithPath: ProcessInfo.processInfo.environment["AWET_SETUPS_LIVE"] ?? "/")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-live-\(UUID().uuidString)")

    struct OnlyTestApps: AppControl {
        let real = MacApps()
        func running() async -> [RunningApp] {
            await MainActor.run { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
            return await real.running().filter { $0.app.bundleID.hasPrefix("com.awet.tes.") }
        }
        private func isOurs(_ pid: Int32) async -> Bool { await running().contains { $0.pid == pid } }
        func locate(_ app: AppReference) async -> URL? { await real.locate(app) }
        func describe(_ url: URL) async -> AppReference? { await real.describe(url) }
        func defaultApp(for kind: DefaultApp) async -> URL? { nil }
        func launch(_ app: URL) async throws -> Int32 { try await real.launch(app) }
        func isReady(_ pid: Int32) async -> Bool { await real.isReady(pid) }
        func isRunning(_ pid: Int32) async -> Bool { await real.isRunning(pid) }
        func bringForward(_ pid: Int32) async { if await isOurs(pid) { await real.bringForward(pid) } }
        func quit(_ pid: Int32) async { if await isOurs(pid) { await real.quit(pid) } }
        func open(_ items: [URL], with app: URL?) async throws { if let app { try await real.open(items, with: app) } }
        func isTerminal(_ app: AppReference) async -> Bool { await real.isTerminal(app) }
        func run(script: URL, in terminal: URL) async throws -> Bool { try await real.run(script: script, in: terminal) }
    }

    private func app(_ kind: String) -> AppReference {
        AppReference(bundleID: "com.awet.tes.\(kind)", name: "Awet Tes \(kind)", path: apps.appendingPathComponent("Awet Tes \(kind).app").path)
    }
    private func service() -> LiveSetupService {
        let mac = FakeMac()
        return LiveSetupService(
            outside: Outside(
                apps: OnlyTestApps(), files: MacFiles(), pages: mac, windows: AccessibilityWindows(), survey: MacSurvey(), processes: ProcessTable(),
                clock: SystemClock(), home: folder.path, ownBundleID: "com.awet.app"),
            events: mac, desk: FakeDesk(), mode: FakeMode(), folder: folder)
    }
    private func open(_ setup: WorkSetup, _ service: LiveSetupService) async -> SetupReport? {
        guard let plan = await service.plan(for: setup.id) else { return nil }
        return await service.open(plan)
    }
    private func cleanUp() async {
        for app in await OnlyTestApps().running() { kill(app.pid, SIGKILL) }
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func `real apps open, wait, come back to their places, and quit`() async throws {
        let service = service()
        let main = try #require(await MacSurvey().displays().first(where: \.isMain))
        let places = [("tes 2", CGRect(x: 120, y: 90, width: 420, height: 300)), ("tes 1", CGRect(x: 610, y: 140, width: 350, height: 260))]
        let work = WorkSetup(
            name: "Tes", items: [SetupItem(.app(app("plain"))), SetupItem(.app(app("slow")))],
            layouts: [WindowLayout(displays: [main.reference], places: places.map { WindowPlace(app: app("plain"), title: $0.0, displayID: main.reference.id, frame: $0.1) })])
        service.save(work)
        let first = try #require(await open(work, service))
        #expect(first.items.map(\.outcome) == [.opened, .opened])
        #expect(first.windows == .placed(2, of: 2))
        let captured = await service.captureWindows(of: work)?.places.filter { $0.app.bundleID == "com.awet.tes.plain" } ?? []
        for (title, frame) in places {
            let now = try #require(captured.first { $0.title == title }?.frame)
            #expect(WindowMath.isThere(now, frame), "\(now) \(frame)")
        }
        #expect(await open(work, service)?.items.map(\.outcome) == [.alreadyOpen, .alreadyOpen])
        #expect(await OnlyTestApps().running().count == 2)

        // The next setup closes both, except the one that says no.
        _ = try await MacApps().launch(URL(fileURLWithPath: app("unsaved").path!))
        let empty = WorkSetup(name: "Kosong")
        service.save(empty)
        let plan = try #require(await service.plan(for: empty.id))
        #expect(Set(plan.closes.map(\.bundleID)) == ["com.awet.tes.plain", "com.awet.tes.slow", "com.awet.tes.unsaved"])
        let closed = try #require(await service.open(plan)).closes
        #expect(Dictionary(uniqueKeysWithValues: closed.map { ($0.app.bundleID, $0.outcome) }) == [
            "com.awet.tes.plain": .closed, "com.awet.tes.slow": .closed, "com.awet.tes.unsaved": .stayedOpen,
        ])
        await cleanUp()
    }

    @Test func `a real terminal takes the command, and its running job is seen`() async throws {
        // macOS learns about installed apps by itself, about one in a test folder only when told.
        LSRegisterURL(URL(fileURLWithPath: try #require(app("term").path)) as CFURL, true)
        let service = service(), place = folder.appendingPathComponent("Badry's \"tes\" $(id)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let work = WorkSetup(name: "Tes", items: [SetupItem(.command(text: "pwd > 'it'\\''s here'; sleep 40", folder: place.path, terminal: app("term")))])
        service.save(work)
        let report = await open(work, service)
        #expect(report?.items.map(\.outcome) == [.opened])
        let file = place.appendingPathComponent("it's here")
        #expect(await eventually { FileManager.default.fileExists(atPath: file.path) })
        #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("Badry's \"tes\" $(id)\n"))
        #expect(await service.plan(for: work.id)?.opens[0].state == .alreadyOpen)

        let empty = WorkSetup(name: "Kosong")
        service.save(empty)
        let plan = try #require(await service.plan(for: empty.id))
        guard case .runningWork(_, let jobs) = plan.questions.first else { Issue.record("not asked"); return await cleanUp() }
        #expect(jobs.count == 1 && plan.closes.isEmpty)
        #expect(await service.open(plan)?.closes.map(\.outcome) == [.runningWork(jobs)])
        #expect(await OnlyTestApps().running().count == 1)
        await cleanUp()
    }

    /// Reads the process list only. Whoever starts this test does it from some terminal, and that one is busy.
    @Test func `the terminal this test runs in counts as busy`() async throws {
        let processes = try #require(await ProcessTable().processes()), running = await MacApps().running()
        #expect(running.contains { $0.hasDockIcon && !RunningWork.inspect($0, isTerminal: false, processes: processes).jobs.isEmpty })
    }
}
