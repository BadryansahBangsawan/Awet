import AwetCore
import Foundation

/// The outside world of the helper that is neither battery nor SMC.
package struct HelperSurroundings {
    package var conflicts: () -> [String]
    package var macOSWantsFull: () -> Bool
    package var isLowPowerModeOn: () -> Bool
    package var setLowPowerMode: (Bool) -> Void
    package var setKeepAwake: (Bool) -> Void
    /// False when macOS refused to book the wake.
    package var scheduleWake: (Date) -> Bool
    package var cancelWake: () -> Void
    package var wokenByTimer: () -> Bool
    package var system: String
    package var now: () -> Date
    package var uptime: () -> TimeInterval

    package init(
        conflicts: @escaping () -> [String], macOSWantsFull: @escaping () -> Bool,
        isLowPowerModeOn: @escaping () -> Bool, setLowPowerMode: @escaping (Bool) -> Void,
        setKeepAwake: @escaping (Bool) -> Void, scheduleWake: @escaping (Date) -> Bool, cancelWake: @escaping () -> Void,
        wokenByTimer: @escaping () -> Bool, system: String,
        now: @escaping () -> Date = Date.init, uptime: @escaping () -> TimeInterval = { Uptime.now }
    ) {
        self.conflicts = conflicts
        self.macOSWantsFull = macOSWantsFull
        self.isLowPowerModeOn = isLowPowerModeOn
        self.setLowPowerMode = setLowPowerMode
        self.setKeepAwake = setKeepAwake
        self.scheduleWake = scheduleWake
        self.cancelWake = cancelWake
        self.wokenByTimer = wokenByTimer
        self.system = system
        self.now = now
        self.uptime = uptime
    }
}

/// The helper without its process: reads, decides, writes and remembers. Use it from one queue only.
package final class HelperCore {
    private static let conflictInterval: TimeInterval = 30
    private static let removalWindow: TimeInterval = 120
    private static let longestSleepProof = 10
    /// Longest stretch of history sent in one answer.
    private static let historyWindow: TimeInterval = 31 * 86_400

    private let source: BatterySource
    private let controller: ChargeController?
    private let store: HelperStore
    private let history: HistoryStore
    private let around: HelperSurroundings
    private var engine = HoldEngine()
    private var state: HelperState
    private var lowPower: LowPowerPolicy
    private var status: BatteryStatus?
    private var lastCommand: ChargeCommand?
    private var conflicts: (names: [String], wantsFull: Bool, at: TimeInterval)?
    private var removalUntil: TimeInterval?
    private var sleepCharging: SleepCharging
    private var wantedCharge = false
    private var keepsAwake = false

    /// `controller` is nil on a Mac whose firmware offers no control Awet knows.
    package init(
        source: BatterySource, controller: ChargeController?, store: HelperStore, history: HistoryStore,
        around: HelperSurroundings
    ) {
        self.source = source
        self.controller = controller
        self.store = store
        self.history = history
        self.around = around
        state = store.load()
        lowPower = LowPowerPolicy(owned: state.ownsLowPowerMode)
        sleepCharging = SleepCharging(record: state.wakeRecord)
        // The last run may have ended in the middle of a stop.
        controller?.restore()
        around.cancelWake()
    }

    /// One look and one decision. Returns the seconds to wait before the next.
    @discardableResult
    package func tick(_ event: EngineEvent = .tick) -> TimeInterval {
        let sample = source.sample()
        guard let controller, !isBeingRemoved else {
            keepAwake(false)
            if let reading = sample?.reading { publish(reading, phase: controller == nil ? .unsupported : .helperMissing) }
            return 10
        }
        let others = look()
        let out = engine.step(EngineInput(
            now: around.now(), uptime: around.uptime(), sample: sample, settings: state.settings, mode: state.mode,
            rules: state.rules, observed: controller.observe(), canCutAdapter: controller.hardware.adapter != nil,
            conflicts: others.names, macOSWantsFull: others.wantsFull,
            mayChargeAsleep: sample.map { mayChargeAsleep($0, event) } ?? false, event: event))
        wantedCharge = out.wantsCharge
        keepAwake(out.keepsAwake)
        for command in out.commands {
            controller.run(command)
            if command != .ledSystem, command != .ledGreen { lastCommand = command }
        }
        if out.mode != state.mode {
            state.mode = out.mode
            store.save(state)
        }
        if let reading = sample?.reading ?? status?.reading { publish(reading, out) }
        if let reading = sample?.reading {
            for kind in out.events {
                history.add(BatteryEvent(
                    date: reading.date, kind: kind, level: reading.level, temperatureC: reading.temperatureC))
            }
            updateLowPowerMode(reading)
        }
        return out.nextCheck
    }

    /// Stops the charge and waits, for at most ten seconds, until the current shows it.
    package func prepareForSleep(wait: (TimeInterval) -> Void) {
        tick(.willSleep)
        for _ in 0..<Self.longestSleepProof {
            guard controller?.observe().chargingAllowed == false,
                  (source.sample()?.reading.currentMA ?? 0) > CutoffProof.noiseMA else { return }
            wait(1)
            tick()
        }
    }

    package func run(_ command: HelperCommand) {
        switch command {
        case .apply(let settings): state.settings = settings
        case .setMode(let mode): state.mode = mode
        case .saveRules(let rules): state.rules = rules
        case .setLowPowerMode(let level): state.lowPowerModeBelow = level
        case .retry: tick(.retry)
        case .prepareForRemoval:
            removalUntil = around.uptime() + Self.removalWindow
            engine = HoldEngine()
            shutDown()
        }
        store.save(state)
        if command != .retry { tick() }
    }

    /// Puts everything back as macOS had it. True when the keys confirm it.
    @discardableResult
    package func shutDown() -> Bool {
        keepAwake(false)
        around.cancelWake()
        if lowPower.owned {
            around.setLowPowerMode(false)
            lowPower.owned = false
            state.ownsLowPowerMode = false
            store.save(state)
        }
        return controller?.restore() ?? true
    }

    package func snapshot() -> HelperSnapshot {
        HelperSnapshot(
            status: status, settings: state.settings, rules: state.rules, lowPowerModeBelow: state.lowPowerModeBelow,
            lastCommand: lastCommand)
    }

    package func history(since date: Date) -> HistoryPage {
        let start = max(date, around.now().addingTimeInterval(-Self.historyWindow))
        return HistoryPage(samples: history.samples(since: start), events: history.events(since: start))
    }

    private var isBeingRemoved: Bool {
        guard let until = removalUntil else { return false }
        if around.uptime() < until { return true }
        removalUntil = nil
        return false
    }

    private func look() -> (names: [String], wantsFull: Bool) {
        let now = around.uptime()
        if let last = conflicts, now - last.at < Self.conflictInterval { return (last.names, last.wantsFull) }
        let found = (names: around.conflicts(), wantsFull: around.macOSWantsFull())
        conflicts = (found.names, found.wantsFull, now)
        return found
    }

    private func publish(_ reading: BatteryReading, _ out: EngineOutput) {
        publish(reading, phase: out.phase, limit: out.limit, resume: out.resume, average: out.averageWatts)
    }

    private func publish(
        _ reading: BatteryReading, phase: ChargePhase, limit: Int? = nil, resume: Int? = nil, average: Double? = nil
    ) {
        let limit = limit ?? state.settings.limit
        var next = BatteryStatus(
            reading: reading, phase: phase, mode: state.mode, effectiveLimit: limit,
            effectiveResume: resume ?? state.settings.resume, averageBatteryWatts: average)
        next.limitReachedAt = LimitForecast.date(for: next)
        status = next
        store.note(RunState(
            phase: phase.logName, command: lastCommand?.rawValue ?? "", limit: limit, mode: state.mode, keepsAwake: keepsAwake,
            sleepCharging: sleepChargingState))
        history.add(BatterySample(
            date: reading.date, level: reading.level, limit: limit, watts: reading.batteryWatts,
            temperatureC: reading.temperatureC))
    }

    private func keepAwake(_ on: Bool) {
        guard on != keepsAwake else { return }
        keepsAwake = on
        around.setKeepAwake(on)
    }

    private func mayChargeAsleep(_ sample: HardwareSample, _ event: EngineEvent) -> Bool {
        let reading = sample.reading
        if reading.batteryWatts > (state.highestWatts ?? 0) + 1 {
            state.highestWatts = reading.batteryWatts
            store.save(state)
        }
        let rule = RuleSchedule.active(state.rules, at: around.now(), calendar: .current)
        // The engine stops up to 1.5% early, so a step must end there too.
        let level = Double(RuleSchedule.effective(state.settings, rule: rule).limit) - HoldEngine.widestMargin
        let may = sleepCharging.mayCharge(
            SleepCharging.Situation(
                now: around.now(), isAsleep: event == .willSleep || !sample.isFullyAwake || (engine.isAsleep && event != .didWake),
                lidClosed: sample.lidClosed, pluggedIn: reading.adapterConnected, wantsCharge: wantedCharge,
                secondsToLimit: SleepCharging.secondsToLimit(reading, level: level, highestWatts: state.highestWatts ?? 0),
                wokenByTimer: around.wokenByTimer(), system: around.system),
            requested: store.wantsSleepCharging, schedule: around.scheduleWake, cancel: around.cancelWake)
        if state.wakeRecord != sleepCharging.record {
            state.wakeRecord = sleepCharging.record
            store.save(state)
        }
        return may
    }

    private var sleepChargingState: String {
        guard let record = state.wakeRecord else { return "off" }
        return record.failed ? "failed" : record.isTrusted ? "on" : "checking \(record.onTime)/\(WakeRecord.needed)"
    }

    private func updateLowPowerMode(_ reading: BatteryReading) {
        let action = lowPower.step(
            level: reading.level, pluggedIn: reading.adapterConnected, below: state.lowPowerModeBelow,
            isOn: around.isLowPowerModeOn())
        if let action { around.setLowPowerMode(action == .turnOn) }
        if state.ownsLowPowerMode != lowPower.owned {
            state.ownsLowPowerMode = lowPower.owned
            store.save(state)
        }
    }
}

enum LimitForecast {
    private static let slowestMA = 100.0

    /// When the present rate reaches the target. nil while nothing flows in.
    static func date(for status: BatteryStatus) -> Date? {
        let reading = status.reading
        let target: Int
        switch status.phase {
        case .charging(let to): target = to
        case .pacing: target = status.mode == .chargeToFull ? 100 : status.effectiveLimit
        default: return nil
        }
        // With a watt cap the average counts; the current of this moment is a pulse or a rest.
        let rate = status.averageBatteryWatts.map { $0 / Double(max(1, reading.voltageMV)) * 1_000_000 } ?? Double(reading.currentMA)
        let missing = Double(target) / 100 * Double(reading.rawMaxMAh) - Double(reading.rawCurrentMAh)
        guard rate >= slowestMA, missing > 0 else { return nil }
        return reading.date.addingTimeInterval(missing / rate * 3600)
    }
}
