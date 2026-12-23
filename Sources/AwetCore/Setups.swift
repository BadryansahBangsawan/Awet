import CoreGraphics
import Foundation
import Observation

// Work setups ("Setup kerja"). How a screen uses this contract:
//
// 1. `await plan(for:)` says what will open, what will close and what must be asked. Nothing has happened yet.
// 2. Show the plan when `plan.needsConfirmation`, collect the user's choices in `SwitchAnswers`.
// 3. `await open(plan, answers:)` does it. Meanwhile `run` holds the progress of every item.
// 4. The returned report (also `lastReport`) names what is missing. Repair the item with `save`, then open again with
//    `plan(for:only:)` holding the ids of the items that failed. Its report still holds the rest of the last one.
// 5. `await finish()` is "Selesai": the Mac mode goes back to the values from before.
//
// Triggers fill `offers`. Show the first one; answer it with `accept` or `dismiss`.

// MARK: - What a setup holds

/// An app by bundle id. The name is for the screen, the path only helps when macOS does not know the id.
public struct AppReference: Codable, Sendable, Hashable, Identifiable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var path: String?
    public init(bundleID: String, name: String, path: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
    /// macOS ignores case in bundle ids.
    public func isSameApp(as other: AppReference) -> Bool { bundleID.lowercased() == other.bundleID.lowercased() }
}

public struct SetupItem: Codable, Sendable, Equatable, Identifiable {
    public enum Content: Codable, Sendable, Equatable {
        case app(AppReference)
        /// nil opens the file in its usual app.
        case file(path: String, app: AppReference?)
        case folder(path: String)
        /// Only http and https. "contoh.com" counts as https, "localhost:3000" as http. nil means the default browser.
        case website(address: String, browser: AppReference?)
        /// Runs exactly as typed, in the user's own shell. nil folder means home, nil terminal the default one.
        case command(text: String, folder: String?, terminal: AppReference?)
    }
    public var id: UUID
    public var content: Content
    public init(id: UUID = UUID(), _ content: Content) {
        self.id = id
        self.content = content
    }

    public var title: String {
        switch content {
        case .app(let app): app.name
        case .file(let path, _), .folder(let path): (path as NSString).lastPathComponent
        case .website(let address, _): address.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        case .command(let text, _, _): text
        }
    }
}

/// A connected display. `id` stays the same for the same display on every port.
public struct DisplayReference: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct WindowPlace: Codable, Sendable, Equatable {
    public var app: AppReference
    /// Helps to tell two windows of one app apart. The order decides when no title fits.
    public var title: String?
    public var displayID: String
    /// In points from the top left corner of its display.
    public var frame: CGRect
    public init(app: AppReference, title: String? = nil, displayID: String, frame: CGRect) {
        self.app = app
        self.title = title
        self.displayID = displayID
        self.frame = frame
    }
}

/// Window places for one set of displays. A setup may hold several: one for the desk, one for the laptop alone.
public struct WindowLayout: Codable, Sendable, Equatable {
    public var displays: [DisplayReference]
    public var places: [WindowPlace]
    public init(displays: [DisplayReference], places: [WindowPlace]) {
        self.displays = displays
        self.places = places
    }
}

/// What a setup changes on the Mac itself. nil leaves that part alone.
public struct MacMode: Codable, Sendable, Equatable {
    public enum Part: String, Codable, Sendable, CaseIterable { case chargeLimit, keepAwake, islandPages }
    public var chargeLimit: Int?
    public var keepAwake: Bool?
    public var islandPages: Set<IslandPage>?
    public init(chargeLimit: Int? = nil, keepAwake: Bool? = nil, islandPages: Set<IslandPage>? = nil) {
        self.chargeLimit = chargeLimit
        self.keepAwake = keepAwake
        self.islandPages = islandPages
    }
    public var parts: Set<Part> {
        var parts: Set<Part> = []
        if chargeLimit != nil { parts.insert(.chargeLimit) }
        if keepAwake != nil { parts.insert(.keepAwake) }
        if islandPages != nil { parts.insert(.islandPages) }
        return parts
    }
}

public struct SetupTrigger: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: Codable, Sendable, Equatable {
        /// `days` uses 1 = Monday ... 7 = Sunday, `minute` counts from midnight, in the time zone the Mac is in now.
        case schedule(days: Set<Int>, minute: Int)
        case display(DisplayReference)
        case disk(DiskReference)
        case wifi(name: String)
    }
    public enum Start: String, Codable, Sendable, CaseIterable { case offer, atOnce }
    public var id: UUID
    public var kind: Kind
    public var start: Start
    public var enabled: Bool
    public init(id: UUID = UUID(), kind: Kind, start: Start = .offer, enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.start = start
        self.enabled = enabled
    }
}

public struct DiskReference: Codable, Sendable, Hashable, Identifiable {
    /// The volume's UUID, or its name when it has none.
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// A global keyboard shortcut. The engine only stores it; the app registers it.
public struct SetupShortcut: Codable, Sendable, Equatable {
    public var keyCode: UInt16
    /// `NSEvent.ModifierFlags.rawValue`
    public var modifiers: UInt
    public var label: String
    public init(keyCode: UInt16, modifiers: UInt, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

public struct WorkSetup: Codable, Sendable, Equatable, Identifiable {
    public enum Origin: Codable, Sendable, Equatable {
        case thisMac
        /// Came from a file. Until `approved`, everything in it that can run code waits for a yes.
        case file(approved: Bool)
    }
    public var id: UUID
    public var name: String
    /// SF Symbol
    public var symbol: String
    public var items: [SetupItem]
    public var layouts: [WindowLayout]
    public var mode: MacMode
    public var triggers: [SetupTrigger]
    /// Switching to this setup quits the apps that are not in it.
    public var closesOthers: Bool
    /// Show the plan before apps close. Questions about running work are asked anyway.
    public var asksBefore: Bool
    /// An automatic start may close apps without offering first. Off unless the user switched it on.
    public var automaticMayClose: Bool
    public var shortcut: SetupShortcut?
    public var origin: Origin
    /// The items of a setup from a file that got their own yes while the whole setup has none. By id, so a later edit on this
    /// Mac stays the user's own. nil in setups stored before this existed.
    public var approvedItems: Set<UUID>?

    public init(
        id: UUID = UUID(), name: String, symbol: String = "square.grid.2x2", items: [SetupItem] = [],
        layouts: [WindowLayout] = [], mode: MacMode = MacMode(), triggers: [SetupTrigger] = [], closesOthers: Bool = true,
        asksBefore: Bool = true, automaticMayClose: Bool = false, shortcut: SetupShortcut? = nil, origin: Origin = .thisMac
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.items = items
        self.layouts = layouts
        self.mode = mode
        self.triggers = triggers
        self.closesOthers = closesOthers
        self.asksBefore = asksBefore
        self.automaticMayClose = automaticMayClose
        self.shortcut = shortcut
        self.origin = origin
    }

    /// False: this item waits for a yes when it can run code.
    public func isApproved(_ item: UUID) -> Bool { origin != .file(approved: false) || approvedItems?.contains(item) == true }
}

// MARK: - Before a switch

public enum MissingReason: Codable, Sendable, Equatable {
    case appNotInstalled
    case fileGone
    /// The disk with this name is not plugged in.
    case diskMissing(String)
}

/// Something still running inside a terminal window.
public struct RunningJob: Codable, Sendable, Equatable, Identifiable {
    /// Process id
    public var id: Int32
    public var name: String
    public init(id: Int32, name: String) {
        self.id = id
        self.name = name
    }
}

public struct SwitchPlan: Sendable, Equatable {
    public struct Opening: Sendable, Equatable, Identifiable {
        public enum State: Sendable, Equatable { case willOpen, alreadyOpen, missing(MissingReason) }
        public var id: UUID { item.id }
        public var item: SetupItem
        public var state: State
        public init(item: SetupItem, state: State) {
            self.item = item
            self.state = state
        }
    }
    public enum Question: Sendable, Equatable {
        /// Quitting this app ends running work. An empty list means Awet cannot see inside and does not know.
        case runningWork(AppReference, [RunningJob])
        /// The setup came from a file; these items can run code and wait for the user's yes.
        case runsCode([SetupItem])
    }
    public var setup: WorkSetup
    public var opens: [Opening]
    /// Apps that get a normal quit. Those with running work are only in `questions`.
    public var closes: [AppReference]
    public var questions: [Question]
    /// The yes to "Tutup yang lain?": the setup is open already, so this only closes apps. nil for a real switch.
    public var closeOffer: SetupOffer.ID?
    /// Only some items, once more: the outcome belongs to the report that is there already.
    public var isRetry: Bool
    public init(
        setup: WorkSetup, opens: [Opening], closes: [AppReference] = [], questions: [Question] = [], closeOffer: SetupOffer.ID? = nil,
        isRetry: Bool = false
    ) {
        self.setup = setup
        self.opens = opens
        self.closes = closes
        self.questions = questions
        self.closeOffer = closeOffer
        self.isRetry = isRetry
    }
    /// False: go straight to `open`.
    public var needsConfirmation: Bool {
        !questions.isEmpty || (!closes.isEmpty && (setup.asksBefore || closeOffer != nil && closes.count > SetupOffer.mostNamed))
    }
    /// What the Setup room is asked to do to put this plan on the screen.
    public var request: String { closeOffer.map(SetupOffer.closeRequest) ?? "setup:open.\(setup.id.uuidString)" }
}

/// The user's choices on the plan. The default answers no to every question.
public struct SwitchAnswers: Sendable, Equatable {
    /// Bundle ids of apps in `closes` the user wants to keep open.
    public var keepOpen: Set<String>
    /// Bundle ids of apps with running work that may be closed anyway. Covers only the jobs the plan showed.
    public var closeRunningWork: Set<String>
    /// Yes to `runsCode`. Remembered for the items the question named, and for the whole setup once every one of them was named.
    public var runsCode: Bool
    public init(keepOpen: Set<String> = [], closeRunningWork: Set<String> = [], runsCode: Bool = false) {
        self.keepOpen = keepOpen
        self.closeRunningWork = closeRunningWork
        self.runsCode = runsCode
    }
}

// MARK: - During and after a switch

public enum OpenFailure: Codable, Sendable, Equatable {
    /// Not ready after 20 seconds. It may still appear.
    case tooSlow
    /// The address is not a web address.
    case badAddress
    /// This terminal takes no commands from other apps.
    case terminalRefuses(String)
    /// macOS could not open it.
    case refused
}

public enum ItemOutcome: Codable, Sendable, Equatable {
    case opened, alreadyOpen
    case notFound(MissingReason)
    case failed(OpenFailure)
    /// From a file and not approved yet.
    case waitsForApproval
    case cancelled

    public var isProblem: Bool {
        switch self {
        case .opened, .alreadyOpen, .cancelled: false
        case .notFound, .failed, .waitsForApproval: true
        }
    }
}

public enum CloseOutcome: Codable, Sendable, Equatable {
    case closed
    /// Still open: the user cancelled the quit, or the app is asking about unsaved work.
    case stayedOpen
    /// Work is running in it and nobody said yes.
    case runningWork([RunningJob])
}

public struct SetupRun: Sendable, Equatable {
    public enum Phase: String, Sendable { case closing, opening, arranging }
    public struct Item: Sendable, Equatable, Identifiable {
        public enum State: Sendable, Equatable { case waiting, opening, done(ItemOutcome) }
        public var id: UUID { item.id }
        public var item: SetupItem
        public var state: State
        public init(item: SetupItem, state: State = .waiting) {
            self.item = item
            self.state = state
        }
    }
    public var setup: WorkSetup
    public var phase: Phase
    public var items: [Item]
    public init(setup: WorkSetup, phase: Phase = .closing, items: [Item]) {
        self.setup = setup
        self.phase = phase
        self.items = items
    }
}

public struct SetupReport: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id: UUID { item.id }
        public var item: SetupItem
        public var outcome: ItemOutcome
        public init(item: SetupItem, outcome: ItemOutcome) {
            self.item = item
            self.outcome = outcome
        }
    }
    public struct Closed: Sendable, Equatable, Identifiable {
        public var id: String { app.bundleID }
        public var app: AppReference
        public var outcome: CloseOutcome
        /// The plan asked about the work in it and got no yes, so it is open because the user wants it.
        public var wasDeclined: Bool
        public init(app: AppReference, outcome: CloseOutcome, wasDeclined: Bool = false) {
            self.app = app
            self.outcome = outcome
            self.wasDeclined = wasDeclined
        }
        public var isProblem: Bool { outcome != .closed && !wasDeclined }
    }
    public enum Windows: Sendable, Equatable {
        case nothingToPlace
        case placed(Int, of: Int)
        case noPermission
    }
    public var setupID: UUID
    public var name: String
    public var date: Date
    public var items: [Item]
    public var closes: [Closed]
    public var windows: Windows
    /// Parts of the Mac mode that could not be set.
    public var modeProblems: Set<MacMode.Part>
    /// Started by a trigger, not by the user.
    public var automatic: Bool
    public init(
        setupID: UUID, name: String, date: Date, items: [Item], closes: [Closed] = [], windows: Windows = .nothingToPlace,
        modeProblems: Set<MacMode.Part> = [], automatic: Bool = false
    ) {
        self.setupID = setupID
        self.name = name
        self.date = date
        self.items = items
        self.closes = closes
        self.windows = windows
        self.modeProblems = modeProblems
        self.automatic = automatic
    }
    public var problems: [Item] { items.filter(\.outcome.isProblem) }
    /// Windows that found no place do not count: an app that comes back with fewer windows than it had is normal, and
    /// there is nothing to repair.
    public var isClean: Bool {
        problems.isEmpty && modeProblems.isEmpty && windows != .noPermission && !closes.contains(where: \.isProblem)
    }

    /// This report after some of its items were opened again. What went wrong with the others stays.
    public func merged(with retry: SetupReport, of setup: WorkSetup) -> SetupReport {
        var merged = retry
        merged.items = setup.items.compactMap { item in
            retry.items.first { $0.id == item.id } ?? items.first { $0.id == item.id }
        }
        merged.closes = closes.filter { old in !retry.closes.contains { $0.app.isSameApp(as: old.app) } } + retry.closes
        // A retry that was stopped, or a setup without places, looked at no window.
        if retry.windows == .nothingToPlace, !setup.layouts.allSatisfy(\.places.isEmpty) { merged.windows = windows }
        return merged
    }
}

// MARK: - Offers

public struct SetupOffer: Sendable, Equatable, Identifiable {
    public enum Reason: Sendable, Equatable {
        /// `late` after the Mac slept or was off at that time.
        case schedule(minute: Int, late: Bool)
        case display(String)
        case disk(String)
        case wifi(String)
        /// The setup opened by itself. These apps do not belong to it; accept closes them.
        case closeOthers([AppReference])
    }
    public var id: UUID
    public var setupID: UUID
    public var name: String
    public var reason: Reason
    public var expires: Date
    public init(id: UUID = UUID(), setupID: UUID, name: String, reason: Reason, expires: Date) {
        self.id = id
        self.setupID = setupID
        self.name = name
        self.reason = reason
        self.expires = expires
    }

    /// The setup is open already; a yes closes the other apps.
    public var closesOthers: Bool {
        if case .closeOthers = reason { true } else { false }
    }
    /// What the Setup room is asked to do about this offer. Closing the rest must never open the setup again.
    public var request: String { closesOthers ? Self.closeRequest(id) : "setup:open.\(setupID.uuidString)" }
    static func closeRequest(_ id: UUID) -> String { "setup:close.\(id.uuidString)" }
    /// The words name up to this many apps. With more, the window shows them before anything closes.
    static let mostNamed = 3
}

// MARK: - Permissions, recording, files

public enum SetupPermission: String, Sendable, CaseIterable {
    /// Window places. Ask when the user first adds one.
    case accessibility
    /// The Wi-Fi name. Ask when the user first adds a Wi-Fi trigger.
    case location
}
public enum PermissionState: String, Sendable { case granted, notAsked, denied }

/// What is connected now, to choose a trigger from.
public struct Surroundings: Sendable, Equatable {
    /// Without the built-in display.
    public var displays: [DisplayReference]
    public var disks: [DiskReference]
    /// nil without Wi-Fi or without the Location permission.
    public var wifi: String?
    public init(displays: [DisplayReference] = [], disks: [DiskReference] = [], wifi: String? = nil) {
        self.displays = displays
        self.disks = disks
        self.wifi = wifi
    }
}

/// "Rekam yang lagi kebuka". The screen lets the user untick items, then puts the rest in a setup and saves it.
public struct SetupRecording: Sendable, Equatable {
    public var items: [SetupItem]
    /// nil without the Accessibility permission.
    public var layout: WindowLayout?
    /// Browsers, or Finder, that did not let Awet read their tabs or folders.
    public var unreadable: [AppReference]
    public init(items: [SetupItem], layout: WindowLayout? = nil, unreadable: [AppReference] = []) {
        self.items = items
        self.layout = layout
        self.unreadable = unreadable
    }
}

public enum SetupFileError: Error, Sendable, Equatable {
    case notASetup, newerVersion, unreadable
    /// The file is fine, but the setup could not be stored. The reason, in words for the user.
    case notStored(String)
}

// MARK: - Service

@MainActor
public protocol SetupService: AnyObject, Observable {
    /// In the user's order.
    var setups: [WorkSetup] { get }
    /// The setup in use, until `finish`. Survives a restart.
    var activeID: UUID? { get }
    /// The switch going on now.
    var run: SetupRun? { get }
    var lastReport: SetupReport? { get }
    /// Oldest first. Empty while a switch runs: what happens then waits.
    var offers: [SetupOffer] { get }
    /// Apps on "jangan ditutup", for every setup.
    var keptApps: [AppReference] { get }
    var permissions: [SetupPermission: PermissionState] { get }
    var surroundings: Surroundings { get }
    /// The last deleted setup, until `undoDelete`, `forgetDeleted` or the next change.
    var deleted: WorkSetup? { get }
    /// Last action that failed, in words for the user.
    var lastError: String? { get }
    /// The user has read it.
    func clearError()

    /// Adds a new setup at the end or replaces the one with the same id. False when it could not be stored.
    @discardableResult func save(_ setup: WorkSetup) -> Bool
    /// The copy comes right after the original, without triggers and shortcut so nothing starts twice.
    @discardableResult func duplicate(_ id: UUID) -> WorkSetup?
    /// `index` is the position in the resulting list.
    func move(_ id: UUID, to index: Int)
    /// Deleting the active setup first gives the Mac mode back.
    func delete(_ id: UUID) async
    func undoDelete()
    /// The time to undo is over.
    func forgetDeleted()
    func setKeptApps(_ apps: [AppReference])

    /// Ngoding, Kuliah, Bengkel, Meeting, each with installed apps only. Not stored until saved.
    func templates() async -> [WorkSetup]
    /// `asking` lets macOS ask for permission to read browser tabs and Finder folders.
    func record(asking: Bool) async -> SetupRecording
    /// The present window places of the apps in this setup, for the displays connected now. nil without permission.
    func captureWindows(of setup: WorkSetup) async -> WindowLayout?

    /// Changes nothing. `only` limits it to some items and closes nothing. nil for an unknown setup.
    func plan(for id: UUID, only items: Set<UUID>?) async -> SwitchPlan?
    /// nil when another switch is still running.
    @discardableResult func open(_ plan: SwitchPlan, answers: SwitchAnswers) async -> SetupReport?
    /// Stops after the item that is opening now.
    func cancelRun()
    /// "Selesai". Apps stay open. False when the Mac mode could not go back; it can be tried again.
    @discardableResult func finish() async -> Bool

    /// Removes the offer and returns its plan, to confirm or open like any other. An offer to close the rest names its
    /// apps: only those are in the plan. It can be accepted once more by its id, so the window can take over the question.
    func accept(_ offer: SetupOffer.ID) async -> SwitchPlan?
    func dismiss(_ offer: SetupOffer.ID)

    /// Shows the macOS question, or System Settings when it was denied before.
    func request(_ permission: SetupPermission)
    func refreshPermissions()

    /// The contents of an `.awetsetup` file.
    func exportFile(_ id: UUID) throws -> Data
    /// Adds the setup with new ids. Throws `SetupFileError`.
    func importFile(_ data: Data) throws -> WorkSetup
}

extension SetupService {
    public func plan(for id: UUID) async -> SwitchPlan? { await plan(for: id, only: nil) }
    @discardableResult public func open(_ plan: SwitchPlan) async -> SetupReport? { await open(plan, answers: SwitchAnswers()) }
}

// MARK: - Mac mode

/// The values from before a setup changed them. Awet stores this on disk before it changes anything.
public struct MacModeValues: Codable, Sendable, Equatable {
    public var chargeLimit: Int?
    public var chargeResume: Int?
    /// The charge rule that was in force, when the limit belongs to a rule and not to the general setting.
    public var chargeRuleID: UUID?
    public var keepAwake: Bool?
    public var islandPages: Set<IslandPage>?
    public init(
        chargeLimit: Int? = nil, chargeResume: Int? = nil, chargeRuleID: UUID? = nil, keepAwake: Bool? = nil,
        islandPages: Set<IslandPage>? = nil
    ) {
        self.chargeLimit = chargeLimit
        self.chargeResume = chargeResume
        self.chargeRuleID = chargeRuleID
        self.keepAwake = keepAwake
        self.islandPages = islandPages
    }
}

/// Connects a setup's Mac mode to the battery service, keep awake and the island. Each call may be repeated with the
/// same values: after a restart `apply` runs again, because macOS drops keep awake with the process.
@MainActor
public protocol MacModeControl: AnyObject {
    func read() async -> MacModeValues
    /// Sets the parts that are not nil and returns those that did not work. The battery's safety rules stay in charge.
    func apply(_ mode: MacMode) async -> Set<MacMode.Part>
    /// Puts these parts back and returns those that did not work. With `chargeRuleID`, limit and resume belong to that
    /// rule even when another one is in force now; when it no longer exists there is nothing to put back.
    func restore(_ values: MacModeValues, parts: Set<MacMode.Part>) async -> Set<MacMode.Part>
}

// MARK: - Words

extension SetupOffer {
    /// "Jam 9. Buka Ngoding?"
    public var text: String {
        switch reason {
        case .schedule(let minute, false): t("Jam %@. Buka %@?", Self.hour(minute), name)
        case .schedule(let minute, true): t("Jam %@ tadi kelewat. Buka %@ sekarang?", Self.hour(minute), name)
        case .display(let display): t("%@ kecolok. Buka %@?", display, name)
        case .disk(let disk): t("Disk %@ kecolok. Buka %@?", disk, name)
        case .wifi(let network): t("Kamu di Wi-Fi %@. Buka %@?", network, name)
        case .closeOthers(let apps):
            apps.count <= Self.mostNamed
                ? t("%@ udah kebuka. Tutup %@?", name, apps.map(\.name).joined(separator: ", ")) : t("%@ udah kebuka. Tutup %d app lain?", name, apps.count)
        }
    }
    private static func hour(_ minute: Int) -> String { minute % 60 == 0 ? "\(minute / 60 % 24)" : Fmt.clock(minute: minute) }
}

extension MissingReason {
    public var text: String {
        switch self {
        case .appNotInstalled: t("Belum kepasang di Mac ini")
        case .fileGone: t("Udah pindah atau dihapus")
        case .diskMissing(let disk): t("Disk %@ belum dicolok", disk)
        }
    }
}

extension ItemOutcome {
    public var text: String {
        switch self {
        case .opened: t("Kebuka")
        case .alreadyOpen: t("Udah kebuka")
        case .notFound(let reason): reason.text
        case .failed(.tooSlow): t("Belum siap setelah 20 detik")
        case .failed(.badAddress): t("Alamat webnya nggak valid")
        case .failed(.terminalRefuses(let app)): t("%@ nggak bisa nerima perintah. Coba pakai Terminal.", app)
        case .failed(.refused): t("macOS nggak bisa ngebukanya")
        case .waitsForApproval: t("Nunggu izin kamu dulu")
        case .cancelled: t("Dibatalin")
        }
    }
}
