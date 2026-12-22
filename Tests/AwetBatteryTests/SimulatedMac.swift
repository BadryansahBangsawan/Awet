import AwetCore
import Foundation
@testable import AwetBattery

/// A battery, a charger and an SMC in memory. Time moves only when a test says so.
final class SimulatedMac: SMCAccess, BatterySource {
    // Faults a test can switch on.
    var ignoresStop = false
    var ignoresAdapterCut = false
    var refusesWrites = false
    var refuse: Set<ChargeWrite> = []
    /// The percentage macOS shows, when it lags behind the raw level.
    var shownPercent: Int?
    /// A value Awet does not know also stops the charge.
    var unknownStops = false
    var unreadable = false
    /// Current that still enters after a stop.
    var leakMA = 0
    /// Seconds until a stop shows in the current.
    var stopDelay: TimeInterval = 2
    /// Seconds between published currents. 0 is live.
    var reportEvery: TimeInterval = 0

    var mAh: Double
    let fullMAh: Double
    var pluggedIn = true
    var lidClosed = false
    var isFullyAwake = true
    var temperatureC = 31.0
    var chargeWatts = 48.0
    var systemWatts = 10.0
    var adapterRatedWatts: Int? = 60
    private(set) var uptime: TimeInterval = 1000
    private(set) var writes: [ChargeWrite] = []
    var keys: [String: (info: SMCKeyInfo, bytes: [UInt8])]
    private var stoppedAt: TimeInterval?
    private var published: (mA: Int, at: TimeInterval)

    static let modernKeys: [String: (info: SMCKeyInfo, bytes: [UInt8])] = [
        "CHTE": (SMCKeyInfo(type: "ui32", size: 4, attributes: 0xD4), [0, 0, 0, 0]),
        "CHIE": (SMCKeyInfo(type: "hex_", size: 1, attributes: 0xD4), [0]),
        "ACLC": (SMCKeyInfo(type: "ui8 ", size: 1, attributes: 0xD4), [4]),
    ]

    init(level: Double, capacity: Double = 4000, keys: [String: (info: SMCKeyInfo, bytes: [UInt8])] = SimulatedMac.modernKeys) {
        fullMAh = capacity
        mAh = level / 100 * capacity
        self.keys = keys
        published = (0, uptime)
    }

    var level: Double { mAh / fullMAh * 100 }
    var stopKeySet: Bool { keys["CHTE"]?.bytes == [1, 0, 0, 0] || keys["CH0B"]?.bytes == [2] }
    var adapterKeySet: Bool { keys["CHIE"]?.bytes == [8] || keys["CH0I"]?.bytes == [1] }
    var isNormal: Bool { !stopKeySet && !adapterKeySet }

    var currentMA: Int {
        guard pluggedIn, !adapterKeySet || ignoresAdapterCut else { return -Int(systemWatts / 12 * 1000) }
        if stopKeySet, !ignoresStop, let stoppedAt, uptime - stoppedAt >= stopDelay { return leakMA }
        if unknownStops, keys["CHTE"]?.bytes == [2, 0, 0, 0] { return 0 }
        return level >= 100 ? 0 : Int(chargeWatts / 12 * 1000)
    }

    func advance(_ seconds: TimeInterval) {
        var left = seconds
        while left > 0 {
            let dt = min(1, left)
            mAh = min(fullMAh, max(0, mAh + Double(currentMA) * dt / 3600))
            uptime += dt
            left -= dt
            if uptime - published.at >= reportEvery { published = (currentMA, uptime) }
        }
    }

    // SMCAccess

    /// Keys whose question gets no answer.
    var silent: Set<String> = []
    func info(_ key: String) -> SMCKeyInfo? { silent.contains(key) ? nil : keys[key]?.info }
    func lacks(_ key: String) -> Bool { !silent.contains(key) && keys[key] == nil }
    func bytes(_ key: String) -> [UInt8]? { keys[key]?.bytes }
    func perform(_ write: ChargeWrite) -> Bool {
        guard !refusesWrites, refuse.remove(write) == nil, keys[write.key] != nil else { return false }
        writes.append(write)
        set(write)
        return true
    }
    /// A write by somebody else, not counted as Awet's.
    func set(_ write: ChargeWrite) {
        let wasStopped = stopKeySet
        keys[write.key]?.bytes = write.bytes
        if stopKeySet, !wasStopped { stoppedAt = uptime }
        if !stopKeySet { stoppedAt = nil }
    }

    // BatterySource

    func sample() -> HardwareSample? {
        guard !unreadable else { return nil }
        return HardwareSample(
            reading: BatteryReading(
                date: Date(timeIntervalSince1970: uptime), percent: shownPercent ?? min(100, Int(level.rounded(.up))),
                rawCurrentMAh: Int(mAh), rawMaxMAh: Int(fullMAh), nominalMAh: 4100, designMAh: 4600,
                currentMA: published.mA, voltageMV: 12_000, isCharging: published.mA > 0, adapterConnected: pluggedIn,
                adapterRatedWatts: pluggedIn ? adapterRatedWatts : nil,
                temperatureC: temperatureC, cycleCount: 100),
            currentMeasuredAt: published.at, lidClosed: lidClosed, isFullyAwake: isFullyAwake)
    }
}

/// Runs the engine against the simulated Mac the way the helper does.
final class Bench {
    let mac: SimulatedMac
    let controller: ChargeController
    var engine = HoldEngine()
    var settings = ChargeSettings()
    var mode = PowerMode.normal
    var rules: [ChargeRule] = []
    var conflicts: [String] = []
    var macOSWantsFull = false
    var events: [BatteryEvent.Kind] = []
    var phases: [ChargePhase] = []
    var highest = 0.0
    private(set) var last = EngineOutput(phase: .unsupported, mode: .normal, limit: 0, resume: 0, nextCheck: 1)

    init(level: Double, limit: Int = 80, resume: Int = 70, capacity: Double = 4000) {
        mac = SimulatedMac(level: level, capacity: capacity)
        controller = ChargeController(
            smc: mac, hardware: ChargeHardware(stop: .chte, adapter: .chie, hasLED: true))
        settings.limit = limit
        settings.resume = resume
    }

    @discardableResult
    func step(_ event: EngineEvent = .tick) -> EngineOutput {
        last = engine.step(EngineInput(
            now: Date(timeIntervalSince1970: 1_797_900_000 + mac.uptime), uptime: mac.uptime, sample: mac.sample(),
            settings: settings, mode: mode, rules: rules, observed: controller.observe(), conflicts: conflicts,
            macOSWantsFull: macOSWantsFull, event: event))
        last.commands.forEach { controller.run($0) }
        mode = last.mode
        events += last.events
        if phases.last != last.phase { phases.append(last.phase) }
        return last
    }

    /// Lets time pass, waking the engine when it asked to be woken.
    func run(_ seconds: TimeInterval, watch: (() -> Void)? = nil) {
        let end = mac.uptime + seconds
        while mac.uptime < end {
            step()
            watch?()
            mac.advance(min(last.nextCheck, end - mac.uptime))
            highest = max(highest, mac.level)
        }
        step()
    }
}
