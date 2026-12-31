import Foundation
import Observation

/// Everything the screens may use. The app fills it with real services, snapshots and tests with demo ones.
@MainActor
public struct AppServices {
    public var battery: any BatteryService
    public var cleanup: any CleanupService
    public var duplicates: any DuplicateService
    public var spaceMap: any SpaceMapService
    public var apps: any AppsService
    public var system: any SystemService
    public var agents: any AgentService
    public var storage: any StorageService
    public var updater: any UpdaterService
    public var setups: any SetupService
    public var saver: any SaverService
    public var cooler: any CoolerService
    public var permissions: any PermissionService
    public var preferences: Preferences

    public init(
        battery: any BatteryService, cleanup: any CleanupService, duplicates: any DuplicateService,
        spaceMap: any SpaceMapService, apps: any AppsService, system: any SystemService, agents: any AgentService,
        storage: any StorageService, updater: any UpdaterService, setups: any SetupService, saver: any SaverService,
        cooler: any CoolerService, permissions: any PermissionService, preferences: Preferences
    ) {
        self.battery = battery
        self.cleanup = cleanup
        self.duplicates = duplicates
        self.spaceMap = spaceMap
        self.apps = apps
        self.system = system
        self.agents = agents
        self.storage = storage
        self.updater = updater
        self.setups = setups
        self.saver = saver
        self.cooler = cooler
        self.permissions = permissions
        self.preferences = preferences
    }
}

@MainActor
public protocol UpdaterService: AnyObject, Observable {
    var currentVersion: String { get }
    /// nil when up to date or not checked yet.
    var availableVersion: String? { get }
    var lastChecked: Date? { get }
    /// False in a build without an update server; `check()` then does nothing.
    var canCheck: Bool { get }
    func check()
}

public enum IslandPage: String, Codable, Sendable, CaseIterable, Identifiable {
    case agent, monitor, battery, cleaning, music, notifications, calendar, timer, downloads, sound
    case clipboard, notes, camera, capture, files, controls, tools, watch, setups, accessories, cooler
    public var id: String { rawValue }
    public static let initial: Set<IslandPage> = [
        .agent, .monitor, .battery, .cleaning, .music, .notifications, .calendar, .timer, .downloads, .sound, .setups,
        .accessories,
    ]
    /// The pages that exist for this user: the cooler's only once a cooler is known.
    public static func offered(coolerKnown: Bool) -> [IslandPage] { allCases.filter { $0 != .cooler || coolerKnown } }
}

/// When the closed island can be seen.
public enum IslandPresence: String, Codable, Sendable, CaseIterable {
    /// Gone while an app fills the screen.
    case auto
    /// Also over an app that fills the screen.
    case always
    /// Only the pointer or news brings it out.
    case hover
}

/// What stands beside the camera while the island is closed.
public enum IslandRest: String, Codable, Sendable, CaseIterable {
    /// The AI tool in use and its quota.
    case agent
    /// What is going on now: timer, song, a Mac kept awake. Without any of them the AI tool.
    case live
}

public enum CompanionPlacement: String, Codable, Sendable, CaseIterable { case both, island, desktop, off }
public enum Appearance: String, Codable, Sendable, CaseIterable { case system, light, dark }

/// User choices that belong to no service. Stored in UserDefaults.
@MainActor
@Observable
public final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults
    public var mascotID: String { didSet { defaults.set(mascotID, forKey: "mascot.id") } }
    /// 0...6
    public var mascotSize: Int { didSet { defaults.set(mascotSize, forKey: "mascot.size") } }
    public var placement: CompanionPlacement { didSet { defaults.set(placement.rawValue, forKey: "companion.placement") } }
    public var islandPages: Set<IslandPage> { didSet { defaults.set(islandPages.map(\.rawValue).sorted(), forKey: "island.pages") } }
    public var islandPresence: IslandPresence { didSet { defaults.set(islandPresence.rawValue, forKey: "island.presence") } }
    public var islandRest: IslandRest { didSet { defaults.set(islandRest.rawValue, forKey: "island.rest") } }
    public var islandOpensOnHover: Bool { didSet { defaults.set(islandOpensOnHover, forKey: "island.hover") } }
    /// A closed island on every other screen too.
    public var islandOnAllScreens: Bool { didSet { defaults.set(islandOnAllScreens, forKey: "island.allScreens") } }
    /// Control, Option, Command and I open and close it from any app.
    public var islandShortcut: Bool { didSet { defaults.set(islandShortcut, forKey: "island.shortcut") } }
    public var islandTellsSongs: Bool { didSet { defaults.set(islandTellsSongs, forKey: "island.songs") } }
    public var islandTellsVolume: Bool { didSet { defaults.set(islandTellsVolume, forKey: "island.volume") } }
    /// Sends the title and the artist of a song to lrclib.net, so it stays off until the user asks for it.
    public var lyrics: Bool { didSet { defaults.set(lyrics, forKey: "island.lyrics") } }
    public var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    /// nil follows the Mac.
    public var language: String? { didSet { defaults.set(language, forKey: "language") } }
    public var notifications: Bool { didSet { defaults.set(notifications, forKey: "notifications") } }
    public var sounds: Bool { didSet { defaults.set(sounds, forKey: "sounds") } }
    public var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: "onboarding.done") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mascotID = defaults.string(forKey: "mascot.id") ?? "oyen"
        mascotSize = defaults.object(forKey: "mascot.size") as? Int ?? 2
        placement = defaults.string(forKey: "companion.placement").flatMap(CompanionPlacement.init) ?? .both
        var pages = (defaults.stringArray(forKey: "island.pages")?.compactMap(IslandPage.init)).map(Set.init) ?? IslandPage.initial
        // Setup came after people had already chosen their pages: it starts on once, then follows their choice.
        if !defaults.bool(forKey: "island.pages.setups") {
            pages.insert(.setups)
            defaults.set(true, forKey: "island.pages.setups")
            if defaults.object(forKey: "island.pages") != nil { defaults.set(pages.map(\.rawValue).sorted(), forKey: "island.pages") }
        }
        islandPages = pages
        islandPresence = defaults.string(forKey: "island.presence").flatMap(IslandPresence.init) ?? .auto
        islandRest = defaults.string(forKey: "island.rest").flatMap(IslandRest.init) ?? .agent
        islandOpensOnHover = defaults.object(forKey: "island.hover") as? Bool ?? true
        islandOnAllScreens = defaults.object(forKey: "island.allScreens") as? Bool ?? false
        islandShortcut = defaults.object(forKey: "island.shortcut") as? Bool ?? false
        islandTellsSongs = defaults.object(forKey: "island.songs") as? Bool ?? false
        islandTellsVolume = defaults.object(forKey: "island.volume") as? Bool ?? false
        lyrics = defaults.object(forKey: "island.lyrics") as? Bool ?? false
        appearance = defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        language = defaults.string(forKey: "language")
        notifications = defaults.object(forKey: "notifications") as? Bool ?? true
        sounds = defaults.bool(forKey: "sounds")
        onboardingDone = defaults.bool(forKey: "onboarding.done")
    }

    /// The cooler's page is switched on by itself once, when a cooler is first known. After that it follows the user's choice.
    public func coolerFound() {
        guard !defaults.bool(forKey: "island.pages.cooler") else { return }
        defaults.set(true, forKey: "island.pages.cooler")
        islandPages.insert(.cooler)
    }
}
