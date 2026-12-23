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
    public var permissions: any PermissionService
    public var preferences: Preferences

    public init(
        battery: any BatteryService, cleanup: any CleanupService, duplicates: any DuplicateService,
        spaceMap: any SpaceMapService, apps: any AppsService, system: any SystemService, agents: any AgentService,
        storage: any StorageService, updater: any UpdaterService, setups: any SetupService, saver: any SaverService,
        permissions: any PermissionService, preferences: Preferences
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
    case clipboard, notes, camera, capture, files, controls, tools, watch, setups
    public var id: String { rawValue }
    public static let initial: Set<IslandPage> = [
        .agent, .monitor, .battery, .cleaning, .music, .notifications, .calendar, .timer, .downloads, .sound, .setups,
    ]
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
        appearance = defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        language = defaults.string(forKey: "language")
        notifications = defaults.object(forKey: "notifications") as? Bool ?? true
        sounds = defaults.bool(forKey: "sounds")
        onboardingDone = defaults.bool(forKey: "onboarding.done")
    }
}
