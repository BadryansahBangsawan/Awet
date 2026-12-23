import CoreGraphics
import Foundation
import Observation

/// Four setups and one demo per state of the spec. Nothing opens, closes or asks macOS for anything.
@MainActor @Observable
public final class DemoSetups: SetupService {
    public enum State: String, CaseIterable, Sendable {
        case ready, active, empty, noAccessibility, noLocation, beforeSwitch, opening, missingItem, importedCommands, offer, lateOffer
    }

    public var setups: [WorkSetup]
    public var activeID: UUID?
    public var run: SetupRun?
    public var lastReport: SetupReport?
    public var offers: [SetupOffer] = []
    public var keptApps = [app("com.spotify.client", "Spotify")]
    public var permissions: [SetupPermission: PermissionState] = [.accessibility: .granted, .location: .granted]
    public var surroundings = Surroundings(
        displays: [DisplayReference(id: "demo-layar", name: "Layar meja")], disks: [DiskReference(id: "demo-disk", name: "Arsip")], wifi: "Kampus")
    public var deleted: WorkSetup?
    public var lastError: String?
    /// Seconds per item while a demo switch runs. Snapshots use 0.
    @ObservationIgnored public var stepDelay = 0.5
    @ObservationIgnored private var deletedIndex = 0
    @ObservationIgnored private let state: State

    public init(_ state: State = .ready) {
        self.state = state
        setups = state == .empty ? [] : Self.four
        let coding = Self.four[0]
        switch state {
        case .ready, .empty, .beforeSwitch: break
        case .active: activeID = coding.id
        case .noAccessibility: permissions[.accessibility] = .notAsked
        case .noLocation:
            permissions[.location] = .denied
            surroundings.wifi = nil
        case .opening:
            run = SetupRun(setup: coding, phase: .opening, items: coding.items.enumerated().map { index, item in
                SetupRun.Item(item: item, state: index < 2 ? .done(.opened) : index == 2 ? .opening : .waiting)
            })
        case .missingItem:
            activeID = coding.id
            lastReport = Self.report(coding, [2: .notFound(.diskMissing("Arsip")), 3: .failed(.tooSlow)])
        case .importedCommands: setups[0].origin = .file(approved: false)
        case .offer: offers = [Self.offer(coding, late: false)]
        case .lateOffer: offers = [Self.offer(coding, late: true)]
        }
    }

    static func app(_ id: String, _ name: String) -> AppReference { AppReference(bundleID: id, name: name) }

    public static let four: [WorkSetup] = {
        let browser = app("com.apple.Safari", "Safari"), terminal = app("com.apple.Terminal", "Terminal"), notes = app("com.apple.Notes", "Catatan")
        return [
            WorkSetup(name: "Ngoding", symbol: "chevron.left.forwardslash.chevron.right", items: [
                SetupItem(.app(app("com.microsoft.VSCode", "Visual Studio Code"))),
                SetupItem(.website(address: "http://localhost:3000", browser: browser)),
                SetupItem(.folder(path: "/Volumes/Arsip/toko-online")),
                SetupItem(.command(text: "bun dev", folder: "~/Projects/toko-online", terminal: terminal)),
            ], mode: MacMode(chargeLimit: 80, keepAwake: true, islandPages: [.agent, .monitor, .battery]),
                triggers: [SetupTrigger(kind: .schedule(days: Set(1...5), minute: 540))]),
            WorkSetup(name: "Kuliah", symbol: "graduationcap", items: [
                SetupItem(.website(address: "https://kampus.example", browser: browser)), SetupItem(.app(notes)),
                SetupItem(.folder(path: "~/Documents/Kuliah")),
            ], triggers: [SetupTrigger(kind: .wifi(name: "Kampus"))]),
            WorkSetup(name: "Bengkel", symbol: "wrench.and.screwdriver", items: [
                SetupItem(.app(app("com.apple.Numbers", "Numbers"))), SetupItem(.app(app("net.whatsapp.WhatsApp", "WhatsApp"))),
                SetupItem(.file(path: "~/Documents/Stok.numbers", app: nil)),
            ], triggers: [SetupTrigger(kind: .disk(DiskReference(id: "demo-disk", name: "Arsip")))]),
            WorkSetup(name: "Meeting", symbol: "video", items: [
                SetupItem(.app(app("us.zoom.xos", "zoom.us"))), SetupItem(.app(app("com.apple.iCal", "Kalender"))), SetupItem(.app(notes)),
            ], mode: MacMode(keepAwake: true)),
        ]
    }()

    static func offer(_ setup: WorkSetup, late: Bool) -> SetupOffer {
        SetupOffer(setupID: setup.id, name: setup.name, reason: .schedule(minute: 540, late: late), expires: Demo.at(late ? 15 : 11, 0))
    }
    static func report(_ setup: WorkSetup, _ problems: [Int: ItemOutcome] = [:]) -> SetupReport {
        SetupReport(setupID: setup.id, name: setup.name, date: Demo.now, items: setup.items.enumerated().map { index, item in
            SetupReport.Item(item: item, outcome: problems[index] ?? .opened)
        }, closes: [SetupReport.Closed(app: app("com.hnc.Discord", "Discord"), outcome: .closed)], windows: .placed(2, of: 2))
    }

    public func save(_ setup: WorkSetup) -> Bool {
        if let i = setups.firstIndex(where: { $0.id == setup.id }) { setups[i] = setup } else { setups.append(setup) }
        deleted = nil
        return true
    }
    public func duplicate(_ id: UUID) -> WorkSetup? {
        guard let i = setups.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = setups[i]
        (copy.id, copy.name, copy.triggers) = (UUID(), t("%@ salinan", copy.name), [])
        setups.insert(copy, at: i + 1)
        return copy
    }
    public func move(_ id: UUID, to index: Int) {
        guard let i = setups.firstIndex(where: { $0.id == id }) else { return }
        let setup = setups.remove(at: i)
        setups.insert(setup, at: min(max(0, index), setups.count))
    }
    public func delete(_ id: UUID) async {
        guard let i = setups.firstIndex(where: { $0.id == id }) else { return }
        if activeID == id { activeID = nil }
        (deletedIndex, deleted) = (i, setups.remove(at: i))
    }
    public func undoDelete() {
        guard let setup = deleted else { return }
        setups.insert(setup, at: min(deletedIndex, setups.count))
        deleted = nil
    }
    public func forgetDeleted() { deleted = nil }
    public func clearError() { lastError = nil }
    public func setKeptApps(_ apps: [AppReference]) { keptApps = apps }
    public func templates() async -> [WorkSetup] { Self.four.map { var copy = $0; copy.id = UUID(); return copy } }
    public func record(asking: Bool) async -> SetupRecording {
        SetupRecording(items: Self.four[0].items, layout: await captureWindows(of: Self.four[0]), unreadable: asking ? [] : [Self.app("com.apple.Safari", "Safari")])
    }
    public func captureWindows(of setup: WorkSetup) async -> WindowLayout? {
        guard permissions[.accessibility] == .granted else { return nil }
        let display = DisplayReference(id: "demo-utama", name: "Layar utama")
        return WindowLayout(displays: [display], places: [
            WindowPlace(app: Self.app("com.apple.Safari", "Safari"), displayID: display.id, frame: CGRect(x: 0, y: 25, width: 720, height: 875))])
    }
    public func plan(for id: UUID, only items: Set<UUID>?) async -> SwitchPlan? {
        guard let setup = setups.first(where: { $0.id == id }) else { return nil }
        let chosen = setup.items.filter { items?.contains($0.id) ?? true }
        let opens = chosen.enumerated().map { index, item in
            SwitchPlan.Opening(item: item, state: state == .missingItem && index == 2 ? .missing(.diskMissing("Arsip")) : .willOpen)
        }
        guard items == nil else { return SwitchPlan(setup: setup, opens: opens, isRetry: true) }
        var questions: [SwitchPlan.Question] = []
        if state == .beforeSwitch {
            let jobs = ["bun", "node", "cargo", "ssh", "python3", "vim"].enumerated().map { RunningJob(id: Int32($0 + 1), name: $1) }
            questions.append(.runningWork(Self.app("com.example.terminal", "iTerm"), jobs))
        }
        if setup.origin == .file(approved: false) {
            questions.append(.runsCode(setup.items.filter { if case .command = $0.content { true } else { false } }))
        }
        return SwitchPlan(setup: setup, opens: opens, closes: [Self.app("com.hnc.Discord", "Discord"), Self.app("ru.keepcoder.Telegram", "Telegram")], questions: questions)
    }
    public func open(_ plan: SwitchPlan, answers: SwitchAnswers) async -> SetupReport? {
        guard run == nil else { return nil }
        run = SetupRun(setup: plan.setup, phase: .opening, items: plan.opens.map { SetupRun.Item(item: $0.item) })
        for i in plan.opens.indices where run != nil {
            run?.items[i].state = .opening
            if stepDelay > 0 { try? await Task.sleep(for: .seconds(stepDelay)) }
            run?.items[i].state = .done(.opened)
        }
        run = nil
        activeID = plan.setup.id
        lastReport = Self.report(plan.setup)
        return lastReport
    }
    public func cancelRun() { run = nil }
    public func finish() async -> Bool { activeID = nil; return true }
    public func accept(_ offer: SetupOffer.ID) async -> SwitchPlan? {
        guard let taken = offers.first(where: { $0.id == offer }) else { return nil }
        dismiss(offer)
        var plan = await plan(for: taken.setupID, only: nil)
        if case .closeOthers(let named) = taken.reason {
            plan?.opens = []
            plan?.closes = named
            plan?.closeOffer = taken.id
        }
        return plan
    }
    public func dismiss(_ offer: SetupOffer.ID) { offers.removeAll { $0.id == offer } }
    public func request(_ permission: SetupPermission) { permissions[permission] = .granted }
    public func refreshPermissions() {}
    public func exportFile(_ id: UUID) throws -> Data { Data() }
    public func importFile(_ data: Data) throws -> WorkSetup {
        var setup = Self.four[0]
        (setup.id, setup.origin) = (UUID(), .file(approved: false))
        setups.append(setup)
        return setup
    }
}
