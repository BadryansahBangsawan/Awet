import AwetCore
import Foundation
import Observation

/// Work setups on this Mac. Opening and closing live in `Switch`, the moments that offer a setup in `Triggers`;
/// this class holds the state, and everything that must survive a restart goes through `SetupStore`.
@MainActor
@Observable
public final class LiveSetupService: SetupService {
    public private(set) var setups: [WorkSetup] = []
    public private(set) var keptApps: [AppReference] = []
    public private(set) var activeID: UUID?
    public private(set) var run: SetupRun?
    public private(set) var lastReport: SetupReport?
    public private(set) var permissions: [SetupPermission: PermissionState] = [:]
    public internal(set) var surroundings = Surroundings()
    public private(set) var deleted: WorkSetup?
    public private(set) var lastError: String?
    var waitingOffers: [SetupOffer] = []
    /// The offer to close the rest that got a yes and was not carried out yet.
    @ObservationIgnored var accepted: SetupOffer?
    public var offers: [SetupOffer] { run == nil ? waitingOffers : [] }

    @ObservationIgnored let outside: Outside
    @ObservationIgnored let events: any EventSource
    @ObservationIgnored let desk: any PermissionDesk
    @ObservationIgnored var memory = SetupMemory()
    @ObservationIgnored var watch: ConnectionWatch?
    /// False between falling asleep and a moment after waking, while displays and disks come back.
    @ObservationIgnored var isAwake = true
    @ObservationIgnored var settling: Task<Void, Never>?
    @ObservationIgnored var background: [Task<Void, Never>] = []
    @ObservationIgnored var timer: Task<Void, Never>?
    @ObservationIgnored private let store: SetupStore
    @ObservationIgnored private let mode: any MacModeControl
    @ObservationIgnored private let runner: CommandRunner
    @ObservationIgnored let planner: Planner
    @ObservationIgnored private let switcher: Switcher
    private typealias Done = (closes: [SetupReport.Closed], items: [SetupReport.Item], windows: SetupReport.Windows)
    @ObservationIgnored private var opening: Task<Done, Never>?
    @ObservationIgnored private var deletedIndex = 0
    /// The Mac mode is being changed or given back.
    @ObservationIgnored private var isChangingMode = false
    /// A newer Awet wrote the file, so this one must not.
    @ObservationIgnored private var isLocked = false

    /// - Parameter mode: connects charge limit, keep awake and island pages. See `MacModeControl`.
    public convenience init(mode: any MacModeControl) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folder = home.appendingPathComponent("Library/Application Support/Awet/Setups")
        self.init(outside: .mac(home: home.path), events: MacEvents(), desk: MacPermissions(), mode: mode, folder: folder)
    }

    init(outside: Outside, events: any EventSource, desk: any PermissionDesk, mode: any MacModeControl, folder: URL) {
        (self.outside, self.events, self.desk, self.mode) = (outside, events, desk, mode)
        store = SetupStore(folder: folder)
        runner = CommandRunner(folder: folder.appendingPathComponent("Runs"), apps: outside.apps, clock: outside.clock)
        planner = Planner(outside: outside, runner: runner)
        switcher = Switcher(outside: outside, runner: runner, planner: planner)
        load()
        desk.onChange = { [weak self] in self?.refreshPermissions() }
        refreshPermissions()
    }

    private func load() {
        switch store.library.read() {
        case .empty: break
        case .value(let library): (setups, keptApps) = (library.setups.elements, library.keptApps.elements)
        case .newer:
            isLocked = true
            lastError = t("Setup kamu dibuat di Awet yang lebih baru. Perbarui Awet buat bukanya.")
        case .damaged(let library):
            (setups, keptApps) = (library?.setups.elements ?? [], library?.keptApps.elements ?? [])
            lastError = library == nil ? t("File setup kamu rusak dan nggak bisa dibaca.") : t("File setup kamu sempat rusak. Yang terakhir tersimpan udah dibalikin.")
        }
        switch store.memory.read() {
        case .value(let found), .damaged(let found?): memory = found
        case .empty, .newer, .damaged(nil): break
        }
        activeID = memory.activeID
    }

    /// Continues after a restart and begins to watch time, displays, disks and Wi-Fi. Repeated calls do nothing.
    public func start() {
        guard background.isEmpty else { return }
        runner.clean()
        background.append(Task { [weak self] in await self?.resumeMode() })
        startTriggers()
    }

    public func stop() {
        background.forEach { $0.cancel() }
        background = []
        timer?.cancel()
        settling?.cancel()
        opening?.cancel()
    }

    // MARK: The list

    @discardableResult
    private func change(_ setups: [WorkSetup], kept: [AppReference]? = nil) -> Bool {
        guard !isLocked else {
            lastError = t("Setup kamu dibuat di Awet yang lebih baru. Perbarui Awet buat bukanya.")
            return false
        }
        let kept = kept ?? keptApps
        do {
            try store.library.write(SetupLibrary(setups: Salvaged(setups), keptApps: Salvaged(kept)))
        } catch {
            lastError = t("Setup-nya gagal disimpan. Cek ruang disk, terus coba lagi.")
            return false
        }
        (self.setups, keptApps, lastError) = (setups, kept, nil)
        return true
    }

    @discardableResult func remember() -> Bool {
        do { try store.memory.write(memory) } catch {
            lastError = t("Setup-nya gagal disimpan. Cek ruang disk, terus coba lagi.")
            return false
        }
        return true
    }

    @discardableResult
    public func save(_ setup: WorkSetup) -> Bool {
        var list = setups
        let before = list.first { $0.id == setup.id }
        if let i = list.firstIndex(where: { $0.id == setup.id }) { list[i] = setup } else { list.append(setup) }
        guard change(list) else { return false }
        deleted = nil
        // A time that passed earlier today waits for its next day.
        passSchedules(of: setup, changedFrom: before)
        waitingOffers.removeAll { offer in offer.setupID == setup.id && before?.triggers != setup.triggers }
        return true
    }

    @discardableResult
    public func duplicate(_ id: UUID) -> WorkSetup? {
        guard let i = setups.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = setups[i]
        copy.id = UUID()
        copy.name = t("%@ salinan", copy.name)
        copy.items = copy.items.map { SetupItem($0.content) }
        if let approved = copy.approvedItems {
            copy.approvedItems = Set(zip(setups[i].items, copy.items).filter { approved.contains($0.0.id) }.map(\.1.id))
        }
        (copy.triggers, copy.shortcut) = ([], nil)
        var list = setups
        list.insert(copy, at: i + 1)
        guard change(list) else { return nil }
        deleted = nil
        return copy
    }

    public func move(_ id: UUID, to index: Int) {
        var list = setups
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        let setup = list.remove(at: i)
        list.insert(setup, at: min(max(0, index), list.count))
        change(list)
    }

    public func delete(_ id: UUID) async {
        if activeID == id, await !finish() { return }
        guard let i = setups.firstIndex(where: { $0.id == id }) else { return }
        var list = setups
        let setup = list.remove(at: i)
        guard change(list) else { return }
        (deleted, deletedIndex) = (setup, i)
        waitingOffers.removeAll { $0.setupID == id }
    }

    public func undoDelete() {
        guard let setup = deleted else { return }
        var list = setups
        list.insert(setup, at: min(deletedIndex, list.count))
        guard change(list) else { return }
        deleted = nil
        passSchedules(of: setup, changedFrom: nil)
    }

    public func forgetDeleted() { deleted = nil }

    public func clearError() { lastError = nil }

    public func setKeptApps(_ apps: [AppReference]) { change(setups, kept: apps) }

    // MARK: Making one

    public func templates() async -> [WorkSetup] { await Templates(apps: outside.apps).all() }

    public func record(asking: Bool) async -> SetupRecording {
        await Recorder(outside: outside).record(asking: asking, windows: permissions[.accessibility] == .granted ? placer : nil)
    }

    public func captureWindows(of setup: WorkSetup) async -> WindowLayout? {
        guard permissions[.accessibility] == .granted else { return nil }
        let wanted = await planner.apps(of: setup)
        return await placer.capture(outside.apps.running().filter { running in wanted.contains { $0.isSameApp(as: running.app) } })
    }

    private var placer: WindowPlacer { WindowPlacer(windows: outside.windows, survey: outside.survey, clock: outside.clock) }

    // MARK: Switching

    public func plan(for id: UUID, only items: Set<UUID>?) async -> SwitchPlan? {
        guard let setup = setups.first(where: { $0.id == id }) else { return nil }
        return await planner.plan(setup, only: items, kept: keptApps, pages: memory.pages)
    }

    @discardableResult
    public func open(_ plan: SwitchPlan, answers: SwitchAnswers) async -> SetupReport? {
        await open(plan, answers: answers, automatic: false)
    }

    func open(_ plan: SwitchPlan, answers: SwitchAnswers, automatic: Bool) async -> SetupReport? {
        guard run == nil, !isChangingMode, setups.contains(where: { $0.id == plan.setup.id }) else { return nil }
        if let offer = plan.closeOffer { return await closeRest(plan, offer: offer, answers: answers) }
        run = SetupRun(setup: plan.setup, items: plan.opens.map { SetupRun.Item(item: $0.item) })
        defer { run = nil }
        waitingOffers.removeAll { $0.setupID == plan.setup.id }
        dropCloseOffers()
        var approved = plan.setup
        if answers.runsCode, approved.origin == .file(approved: false), let i = setups.firstIndex(where: { $0.id == plan.setup.id }) {
            // Only what the plan showed was approved. A later edit on this Mac is the user's own.
            guard setups[i].items == plan.setup.items else { return nil }
            var list = setups
            list[i] = planner.approve(plan, in: list[i])
            if list != setups { change(list) }
            approved = planner.approve(plan, in: approved)
        }
        if memory.activeID != plan.setup.id { memory.pages = [:] }
        let modeProblems = await enter(plan.setup)
        let kept = keptApps, windowsAllowed = permissions[.accessibility] == .granted
        let work = Task { [switcher, placer, outside, approved, pages = memory.pages, weak self] () -> Done in
            let tell: @MainActor @Sendable (Switcher.Step) -> Void = { self?.note($0) }
            let closes = await switcher.close(plan, answers: answers, kept: kept)
            tell(.phase(.opening))
            var items: [SetupReport.Item] = []
            for opening in plan.opens {
                tell(.item(opening.item.id, .opening))
                let outcome = await switcher.open(opening.item, approved: approved.isApproved(opening.item.id), pages: pages, tell: tell)
                tell(.item(opening.item.id, .done(outcome)))
                items.append(SetupReport.Item(item: opening.item, outcome: outcome))
            }
            guard !plan.setup.layouts.allSatisfy(\.places.isEmpty), !plan.opens.isEmpty, !Task.isCancelled else { return (closes, items, .nothingToPlace) }
            guard windowsAllowed else { return (closes, items, .noPermission) }
            tell(.phase(.arranging))
            return (closes, items, await placer.restore(plan.setup.layouts, running: outside.apps.running()))
        }
        opening = work
        let done = await work.value
        opening = nil
        remember()
        var report = SetupReport(
            setupID: plan.setup.id, name: plan.setup.name, date: outside.clock.now, items: done.items,
            closes: await switcher.lookAgain(at: done.closes),
            windows: done.windows,
            modeProblems: modeProblems, automatic: automatic)
        if plan.isRetry, var last = lastReport, last.setupID == report.setupID {
            last.closes = await switcher.lookAgain(at: last.closes)
            report = last.merged(with: report, of: plan.setup)
        }
        lastReport = report
        return report
    }

    /// The setup is open already: its apps, commands and Mac mode are left as they are now.
    private func closeRest(_ plan: SwitchPlan, offer: SetupOffer.ID, answers: SwitchAnswers) async -> SetupReport? {
        guard accepted?.id == offer, activeID == plan.setup.id else { return nil }
        dropCloseOffers()
        run = SetupRun(setup: plan.setup, items: [])
        defer { run = nil }
        // The setup or the kept apps may have changed while the question was on the screen.
        guard let now = await self.plan(for: plan.setup.id, only: nil) else { return nil }
        let still = now.leaving, kept = keptApps
        let work = Task { [switcher] () -> Done in
            (await switcher.close(plan.onlyClosing(still, for: offer), answers: answers, kept: kept), [], .nothingToPlace)
        }
        opening = work
        let done = await work.value
        opening = nil
        let report = SetupReport(
            setupID: plan.setup.id, name: plan.setup.name, date: outside.clock.now, items: [], closes: await switcher.lookAgain(at: done.closes))
        // What did not open is still to be repaired; what did not close joins it.
        if !report.isClean {
            var last = lastReport?.setupID == report.setupID ? lastReport ?? report : report
            last.closes = last.closes.filter { old in !report.closes.contains { $0.app.isSameApp(as: old.app) } } + report.closes
            last.automatic = false
            lastReport = last
        }
        return report
    }

    private func note(_ step: Switcher.Step) {
        switch step {
        case .phase(let phase): run?.phase = phase
        case .item(let id, let state):
            if let i = run?.items.firstIndex(where: { $0.id == id }) { run?.items[i].state = state }
        case .page(let id, let browser): memory.pages[id] = browser
        }
    }

    public func cancelRun() { opening?.cancel() }

    // MARK: Mac mode

    /// The values from before are on the disk before anything changes.
    private func enter(_ setup: WorkSetup) async -> Set<MacMode.Part> {
        isChangingMode = true
        defer { isChangingMode = false }
        let new = setup.mode.parts
        var before = memory.before ?? SetupMemory.Before(values: MacModeValues(), parts: [])
        // What the last setup changed and this one leaves alone goes back first.
        let leaving = before.parts.subtracting(new)
        if !leaving.isEmpty { before.parts.subtract(leaving.subtracting(await mode.restore(before.values, parts: leaving))) }
        let fresh = new.subtracting(before.parts)
        if !fresh.isEmpty {
            before.values.take(fresh, from: await mode.read())
            before.parts.formUnion(fresh)
        }
        memory.before = before.parts.isEmpty ? nil : before
        memory.activeID = setup.id
        guard remember() else { return new }
        activeID = setup.id
        return new.isEmpty ? [] : await mode.apply(setup.mode)
    }

    @discardableResult
    public func finish() async -> Bool {
        guard run == nil, !isChangingMode else {
            lastError = t("Tunggu sebentar, setup-nya masih dibuka.")
            return false
        }
        isChangingMode = true
        defer { isChangingMode = false }
        if var before = memory.before {
            before.parts = await mode.restore(before.values, parts: before.parts)
            memory.before = before.parts.isEmpty ? nil : before
            guard before.parts.isEmpty else {
                remember()
                lastError = t("Mode Mac belum bisa dibalikin. Coba lagi sebentar lagi.")
                return false
            }
        }
        (memory.activeID, memory.pages) = (nil, [:])
        activeID = nil
        dropCloseOffers()
        lastError = nil
        return remember()
    }

    /// After a restart only keep awake is gone, because it ends with the process. The limit and the pages are stored where
    /// they belong, and may have been changed by hand since. What was added to the setup later waits for its next opening.
    private func resumeMode() async {
        guard run == nil, !isChangingMode, let id = memory.activeID else { return }
        guard let setup = setups.first(where: { $0.id == id }) else {
            _ = await finish()
            return
        }
        isChangingMode = true
        defer { isChangingMode = false }
        if let keep = setup.mode.keepAwake, memory.before?.parts.contains(.keepAwake) == true {
            _ = await mode.apply(MacMode(keepAwake: keep))
        }
    }

    // MARK: Permissions and files

    public func request(_ permission: SetupPermission) {
        let asked = memory.asked.contains(permission.rawValue)
        memory.asked.insert(permission.rawValue)
        remember()
        desk.request(permission, askedBefore: asked)
        refreshPermissions()
    }

    public func refreshPermissions() {
        for permission in SetupPermission.allCases {
            permissions[permission] = desk.state(of: permission, askedBefore: memory.asked.contains(permission.rawValue))
        }
        if background.isEmpty == false { Task { [weak self] in await self?.look(at: .wifi) } }
    }

    public func exportFile(_ id: UUID) throws -> Data {
        guard let setup = setups.first(where: { $0.id == id }) else { throw SetupFileError.unreadable }
        return try SetupExchange.export(setup, home: outside.home)
    }

    public func importFile(_ data: Data) throws -> WorkSetup {
        let setup = try SetupExchange.read(data)
        guard save(setup) else { throw SetupFileError.notStored(lastError ?? t("Nggak bisa disimpan.")) }
        return setup
    }
}

private extension MacModeValues {
    mutating func take(_ parts: Set<MacMode.Part>, from now: MacModeValues) {
        if parts.contains(.chargeLimit) { (chargeLimit, chargeResume, chargeRuleID) = (now.chargeLimit, now.chargeResume, now.chargeRuleID) }
        if parts.contains(.keepAwake) { keepAwake = now.keepAwake }
        if parts.contains(.islandPages) { islandPages = now.islandPages }
    }
}
