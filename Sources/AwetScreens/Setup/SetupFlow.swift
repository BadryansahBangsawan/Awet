import AppKit
import AwetCore
import Observation
import UniformTypeIdentifiers

/// Where the Setup room is and what it asks. The service holds the setups; this holds only the screen.
@MainActor
@Observable
final class SetupFlow {
    enum Route: Equatable {
        case list
        case editor(UUID)
        case record
        case report
    }

    enum Card: Equatable {
        case new, options, mode, kept, add
        /// The entries of one tile.
        case entries(UUID)
        /// nil makes a new terminal tile.
        case terminal(UUID?)
        /// nil makes a new trigger.
        case trigger(UUID?)
        /// Repair of one item that did not open.
        case fix(UUID)
    }

    var route: Route = .list
    var card: Card?
    /// The switch that waits for a yes, with the user's choices so far.
    var plan: SwitchPlan?
    var answers = SwitchAnswers()
    /// A short line about something that did not work.
    var notice: String?
    /// What the line at the bottom says: that, or what the service could not do.
    var trouble: String? { notice ?? setups.lastError }
    private(set) var isPlanning = false

    let setups: any SetupService
    @ObservationIgnored private let preferences: Preferences?
    /// Sleeps while an undo is on the screen. Tests bring their own clock.
    @ObservationIgnored var wait: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    /// Long enough to read the line and reach the button.
    static let undoTime: TimeInterval = 8

    /// What the island shows now, the start of a setup's own choice.
    var islandPagesNow: Set<IslandPage> { preferences?.islandPages ?? IslandPage.initial }

    init(setups: any SetupService, preferences: Preferences? = nil, route: Route = .list, card: Card? = nil) {
        self.preferences = preferences
        self.setups = setups
        self.route = route
        self.card = card
    }

    func setup(_ id: UUID) -> WorkSetup? { setups.setups.first { $0.id == id } }

    func change(_ id: UUID, _ edit: (inout WorkSetup) -> Void) {
        guard var setup = setup(id) else { return }
        edit(&setup)
        if !setups.save(setup) { notice = setups.lastError ?? t("Nggak bisa disimpan.") }
    }

    @discardableResult
    func create(_ setup: WorkSetup) -> Bool {
        guard setups.save(setup) else {
            notice = setups.lastError ?? t("Nggak bisa disimpan.")
            return false
        }
        card = nil
        route = .editor(setup.id)
        return true
    }

    var newSetup: WorkSetup { WorkSetup(name: freeName(t("Setup baru"))) }

    func freeName(_ base: String) -> String {
        var name = base
        var number = 2
        while setups.setups.contains(where: { $0.name == name }) {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    func dismissTrouble() {
        // The same words twice are one message.
        if notice == nil || notice == setups.lastError { setups.clearError() }
        notice = nil
    }

    /// Runs while "Batalin" can be seen. Cancelled when it leaves the screen, so the undo is still there on the way back.
    func endUndo(of id: UUID) async {
        guard (try? await wait(Self.undoTime)) != nil, !Task.isCancelled, setups.deleted?.id == id else { return }
        setups.forgetDeleted()
    }

    // MARK: switching

    /// Plans, then asks when something has to be asked, else opens at once.
    func start(_ id: UUID) async { await ask { await $0.plan(for: id) } }

    /// The yes to an offer, with the same questions as any other switch.
    func accept(_ offer: SetupOffer.ID) async { await ask { await $0.accept(offer) } }

    private func ask(_ makePlan: (any SetupService) async -> SwitchPlan?) async {
        guard !isPlanning, setups.run == nil else { return }
        isPlanning = true
        let planned = await makePlan(setups)
        isPlanning = false
        guard let planned else { return }
        card = nil
        if planned.needsConfirmation {
            answers = SwitchAnswers()
            plan = planned
        } else {
            await run(planned, SwitchAnswers())
        }
    }

    func confirm() async {
        guard let planned = plan else { return }
        plan = nil
        await run(planned, answers)
    }

    func cancel() {
        plan = nil
        answers = SwitchAnswers()
    }

    func keep(_ app: AppReference) {
        if answers.keepOpen.remove(app.bundleID) == nil { answers.keepOpen.insert(app.bundleID) }
    }

    /// Opens some items of a setup again, after a repair. Closes nothing.
    func retry(_ setupID: UUID, _ items: Set<UUID>, runsCode: Bool = false) async {
        card = nil
        guard let planned = await setups.plan(for: setupID, only: items) else { return }
        await run(planned, SwitchAnswers(runsCode: runsCode))
    }

    private func run(_ planned: SwitchPlan, _ answers: SwitchAnswers) async {
        notice = nil
        guard let report = await setups.open(planned, answers: answers) else {
            // The moment to close the rest has passed. Nothing happened, so there is nothing to say.
            if planned.closeOffer != nil { return }
            notice = setups.lastError ?? t("Masih ada setup yang lagi dibuka.")
            return
        }
        if !report.isClean { route = .report } else if route == .report { route = .list }
    }

    func finish() async {
        if await !setups.finish() { notice = setups.lastError }
    }

    func delete(_ id: UUID) async {
        card = nil
        route = .list
        await setups.delete(id)
    }

    // MARK: repair

    /// Puts other content in an item and opens it.
    func replace(_ itemID: UUID, in setupID: UUID, with content: SetupItem.Content) async {
        change(setupID) { setup in
            if let i = setup.items.firstIndex(where: { $0.id == itemID }) { setup.items[i].content = content }
        }
        await retry(setupID, [itemID])
    }

    /// Without those taken out of the setup since: there is nothing left to repair.
    func items(of report: SetupReport) -> [SetupReport.Item] {
        guard let setup = setup(report.setupID) else { return report.items }
        return report.items.filter { shown in setup.items.contains { $0.id == shown.id } }
    }

    func remove(_ itemIDs: [UUID], from setupID: UUID) {
        change(setupID) { $0.items.removeAll { itemIDs.contains($0.id) } }
        card = nil
    }

    // MARK: files

    func importFile(_ url: URL) {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size < 5_000_000 else { throw SetupFileError.notASetup }
            let setup = try setups.importFile(Data(contentsOf: url))
            card = nil
            route = .editor(setup.id)
        } catch {
            notice = Self.words(for: error)
        }
    }

    func export(_ id: UUID, to url: URL) {
        do { try setups.exportFile(id).write(to: url, options: .atomic) } catch { notice = Self.words(for: error) }
    }

    static func words(for error: Error) -> String {
        switch error as? SetupFileError {
        case .notASetup: t("Itu bukan file setup Awet.")
        case .newerVersion: t("File itu dibuat di Awet yang lebih baru. Perbarui Awet dulu.")
        case .unreadable: t("File setup-nya nggak bisa dibaca.")
        case .notStored(let reason): reason
        case nil: error.localizedDescription
        }
    }
}

/// The macOS open and save panels.
@MainActor
enum SetupPanels {
    static func apps() async -> [URL] {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = t("Tambah")
        return await panel.begin() == .OK ? panel.urls : []
    }

    static func files(folders: Bool, many: Bool = true) async -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = many
        panel.prompt = t("Pilih")
        return await panel.begin() == .OK ? panel.urls : []
    }

    static func save(name: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + ".awetsetup"
        panel.prompt = t("Simpan")
        return await panel.begin() == .OK ? panel.url : nil
    }
}
