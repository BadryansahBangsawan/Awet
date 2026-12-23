import Foundation
import Observation

/// One sample of the battery, as the hardware reports it.
public struct BatteryReading: Codable, Sendable, Equatable {
    public var date: Date
    /// The rounded percentage macOS shows.
    public var percent: Int
    public var rawCurrentMAh: Int
    public var rawMaxMAh: Int
    public var nominalMAh: Int
    public var designMAh: Int
    /// Signed: positive flows into the battery.
    public var currentMA: Int
    public var voltageMV: Int
    public var isCharging: Bool
    public var adapterConnected: Bool
    /// What the adapter is rated for, not what it delivers.
    public var adapterRatedWatts: Int?
    /// What the adapter delivers right now.
    public var adapterInputWatts: Double?
    /// What the Mac itself uses right now.
    public var systemWatts: Double?
    public var temperatureC: Double
    public var cycleCount: Int

    public init(
        date: Date = Date(), percent: Int, rawCurrentMAh: Int, rawMaxMAh: Int, nominalMAh: Int, designMAh: Int,
        currentMA: Int, voltageMV: Int, isCharging: Bool, adapterConnected: Bool, adapterRatedWatts: Int? = nil,
        adapterInputWatts: Double? = nil, systemWatts: Double? = nil, temperatureC: Double, cycleCount: Int
    ) {
        self.date = date
        self.percent = percent
        self.rawCurrentMAh = rawCurrentMAh
        self.rawMaxMAh = rawMaxMAh
        self.nominalMAh = nominalMAh
        self.designMAh = designMAh
        self.currentMA = currentMA
        self.voltageMV = voltageMV
        self.isCharging = isCharging
        self.adapterConnected = adapterConnected
        self.adapterRatedWatts = adapterRatedWatts
        self.adapterInputWatts = adapterInputWatts
        self.systemWatts = systemWatts
        self.temperatureC = temperatureC
        self.cycleCount = cycleCount
    }

    /// Unrounded charge level. Decisions use this, never `percent`.
    public var level: Double { rawMaxMAh > 0 ? Double(rawCurrentMAh) / Double(rawMaxMAh) * 100 : Double(percent) }
    /// Signed: positive flows into the battery.
    public var batteryWatts: Double { Double(currentMA) * Double(voltageMV) / 1_000_000 }
    public var healthPercent: Double { designMAh > 0 ? min(100, Double(nominalMAh) / Double(designMAh) * 100) : 0 }
}

/// The two valves on the power flow. `chargeToFull` ends by itself at 100% or on unplug.
public enum PowerMode: String, Codable, Sendable, CaseIterable {
    case normal, chargeToFull, adapterOnly, batteryOnly
}

public struct ChargeSettings: Codable, Sendable, Equatable {
    public var enabled = true
    public var limit = 80
    public var resume = 70
    public var heatHoldEnabled = true
    public var heatLimitC = 40.0
    public var heatReleaseC = 38.0
    /// Average power into the battery. Reached by switching charging on and off, because macOS has no
    /// documented current limit: the peak stays what the hardware chooses. nil means no cap.
    public var maxBatteryWatts: Double?
    /// Below this level charging is always allowed, whatever else is set.
    public var safeFloor = 15

    public init() {}

    public static let limitRange = 50...100
    public static let wattsRange = 5.0...60.0

    /// Clamped to values the engine accepts.
    public var normalized: ChargeSettings {
        var s = self
        s.limit = min(max(limit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        s.safeFloor = min(max(safeFloor, 10), 30)
        s.resume = min(max(resume, s.safeFloor + 5), s.limit - 2)
        s.heatLimitC = min(max(heatLimitC, 30), 50)
        s.heatReleaseC = min(max(heatReleaseC, 25), s.heatLimitC - 1)
        s.maxBatteryWatts = maxBatteryWatts.map { min(max($0, Self.wattsRange.lowerBound), Self.wattsRange.upperBound) }
        return s
    }
}

/// Why the battery is or is not charging. Exactly one is true at a time.
public enum ChargePhase: Codable, Sendable, Equatable {
    case unplugged
    case charging(to: Int)
    case holding(at: Int)
    /// Resting between charge pulses to stay under `maxBatteryWatts`.
    case pacing(watts: Double)
    case heatPaused(temperatureC: Double)
    /// The user closed the battery valve.
    case adapterOnly
    /// The user closed the adapter valve.
    case batteryOnly
    /// Above the limit: running from the battery until back at it.
    case drainingToLimit(Int)
    /// Charging despite the stop command. Never shown as holding.
    case stillCharging
    /// macOS charges for its own calibration; nobody can stop that.
    case calibrating
    /// The helper is missing or not approved, so nothing is controlled.
    case helperMissing
    /// Another app controls charging.
    case conflict([String])
    /// The battery gives no readings right now.
    case unreadable
    /// This Mac's firmware offers no charge control Awet knows.
    case unsupported
}

public struct BatteryStatus: Codable, Sendable, Equatable {
    public var reading: BatteryReading
    public var phase: ChargePhase
    public var mode: PowerMode
    public var effectiveLimit: Int
    public var effectiveResume: Int
    /// Measured average over the pacing window, only while a watt cap is set.
    public var averageBatteryWatts: Double?
    /// When charging reaches the limit, at the present rate.
    public var limitReachedAt: Date?
    /// True while the percentage macOS shows is above the limit although the real level is below it: macOS is late with
    /// its number, for example after a sleep. The limit works; charging waits so the number does not climb further.
    public var shownPercentIsBehind: Bool?
    /// True while the battery stays above the limit only because the lid is closed: a Mac on its display must not lose the
    /// adapter, so the battery comes down once the lid is open.
    public var waitsForLid: Bool?
    /// When the Mac last woke above the limit after a charge in sleep that nobody asked for. It stays after the battery
    /// is back at the limit, so tell the user once for each date.
    public var passedLimitAsleepAt: Date?

    public init(
        reading: BatteryReading, phase: ChargePhase, mode: PowerMode = .normal, effectiveLimit: Int = 80,
        effectiveResume: Int = 70, averageBatteryWatts: Double? = nil, limitReachedAt: Date? = nil,
        shownPercentIsBehind: Bool? = nil, passedLimitAsleepAt: Date? = nil
    ) {
        self.reading = reading
        self.phase = phase
        self.mode = mode
        self.effectiveLimit = effectiveLimit
        self.effectiveResume = effectiveResume
        self.averageBatteryWatts = averageBatteryWatts
        self.limitReachedAt = limitReachedAt
        self.shownPercentIsBehind = shownPercentIsBehind
        self.passedLimitAsleepAt = passedLimitAsleepAt
    }
}

public enum PlaceKind: String, Codable, Sendable, CaseIterable { case home, work, travel, pin }

/// A limit that applies on some days between two times. `days` uses 1 = Monday ... 7 = Sunday.
public struct ChargeRule: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var place: PlaceKind
    public var days: Set<Int>
    /// Minutes after midnight. An end before the start runs past midnight.
    public var startMinute: Int
    public var endMinute: Int
    public var limit: Int
    public var resume: Int
    public var enabled: Bool

    public init(
        id: UUID = UUID(), place: PlaceKind, days: Set<Int>, startMinute: Int, endMinute: Int, limit: Int,
        resume: Int, enabled: Bool = true
    ) {
        self.id = id
        self.place = place
        self.days = days
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.limit = limit
        self.resume = resume
        self.enabled = enabled
    }
}

public struct BatterySample: Codable, Sendable, Equatable {
    public var date: Date
    public var level: Double
    public var limit: Int
    public var watts: Double
    public var temperatureC: Double
    public init(date: Date, level: Double, limit: Int, watts: Double, temperatureC: Double) {
        self.date = date
        self.level = level
        self.limit = limit
        self.watts = watts
        self.temperatureC = temperatureC
    }
}

public struct BatteryEvent: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case limitReached, resumed, heatPaused, chargedToFull, ruleStarted, unplugged, plugged, cutoffFailed, calibration
        /// What the user chose. Written by the app, because the helper keeps no events of it.
        case tapClosed, adapterCut, fillStarted, backToNormal
        public static let choices: Set<Kind> = [.tapClosed, .adapterCut, .fillStarted, .backToNormal]
    }
    public var id: UUID
    public var date: Date
    public var kind: Kind
    public var level: Double
    public var temperatureC: Double?
    public init(id: UUID = UUID(), date: Date, kind: Kind, level: Double, temperatureC: Double? = nil) {
        self.id = id
        self.date = date
        self.kind = kind
        self.level = level
        self.temperatureC = temperatureC
    }
}

@MainActor
public protocol BatteryService: AnyObject, Observable {
    /// nil until the first reading, or on a Mac without a battery.
    var status: BatteryStatus? { get }
    var settings: ChargeSettings { get }
    var rules: [ChargeRule] { get }
    var lowPowerModeBelow: Int? { get }
    /// Last action that failed, in words for the user.
    var lastError: String? { get }
    func dismissNotice()
    /// The app carries a newer helper than the installed one; `installHelper()` replaces it.
    var helperUpdateAvailable: Bool { get }
    /// The helper's files are on this Mac, also when it does not answer. The phase tells only whether it answers.
    var isHelperInstalled: Bool { get }
    /// Such as "Mac16,12".
    var macModel: String { get }

    func apply(_ settings: ChargeSettings) async
    func setMode(_ mode: PowerMode) async
    func save(rule: ChargeRule) async
    func delete(ruleID: UUID) async
    func setLowPowerMode(below level: Int?) async
    func samples(since: Date) async -> [BatterySample]
    func events(since: Date) async -> [BatteryEvent]
    /// Asks for the administrator password once and installs the helper.
    func installHelper() async
    func removeHelper() async
    func retryCutoff() async
    /// Text the user can send when the cutoff fails. Holds no personal data.
    func diagnosticReport() async -> String
}

extension BatteryService {
    /// The user saw `lastError` and closed what showed it. Only news goes away with this; a fault that still holds stays.
    public func dismissNotice() {}
}

extension BatteryService {
    /// For services without real files.
    public var isHelperInstalled: Bool {
        switch status?.phase {
        case nil, .helperMissing, .unsupported: false
        default: true
        }
    }
}
