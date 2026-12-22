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
    package var findApp: (String) -> AppPresence
    package var now: () -> Date
    package var uptime: () -> TimeInterval

    package init(
        conflicts: @escaping () -> [String], macOSWantsFull: @escaping () -> Bool,
        isLowPowerModeOn: @escaping () -> Bool, setLowPowerMode: @escaping (Bool) -> Void,
        setKeepAwake: @escaping (Bool) -> Void, scheduleWake: @escaping (Date) -> Bool, cancelWake: @escaping () -> Void,
        wokenByTimer: @escaping () -> Bool, system: String, findApp: @escaping (String) -> AppPresence = AppPresence.look,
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
        self.findApp = findApp
        self.now = now
        self.uptime = uptime
    }
}

/// The helper without its process: reads, decides, writes and remembers. Use it from one queue only.
package final class HelperCore {
    private static let conflictInterval: TimeInterval = 30
    private static let removalWindow: TimeInterval = 120
    private static let longestSleepProof = 10
    /// Asleep with the adapter cut the battery drains. macOS sleeps after 30 s, answer or not.
    private static let longestSleepProofWhileCut = 25
    /// The app must be missing at this many looks in a row. An update replaces it within seconds.
    private static let looksBeforeGone = 10
    private static let appInterval: TimeInterval = 60
    private static let placesKept = 4
    /// Longest stretch of history sent in one answer.
    private static let historyWindow: TimeInterval = 31 * 86_400

    private let source: BatterySource
    private let controller: ChargeController?
    private let store: HelperStore
    private let history: HistoryStore
    private let around: HelperSurroundings
    private var engine: HoldEngine
    private var state: HelperState
    private var lowPower: LowPowerPolicy
    private var status: BatteryStatus?
    private var lastCommand: ChargeCommand?
    private var conflicts: (names: [String], wantsFull: Bool, at: TimeInterval)?
    private var removalUntil: TimeInterval?
    private var sleepCharging: SleepCharging
    private var wantedCharge = false
    private var keepsAwake = false
    /// The next wake booked to look at a charge that began below the floor.
    private var floorWake: Date?
    /// The first look of the sleep that is going on.
    private var sleepStart: (level: Double, limit: Int, mayPass: Bool)?
    private var missingLooks = 0
    private var nextAppLook = -TimeInterval.infinity
    /// Awet was deleted, so nobody can change the limit any more. The process should shut down and stay down.
    package private(set) var shouldLeave = false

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
        let restored = controller?.restore() ?? true
        engine = HoldEngine(memory: state.engine ?? EngineMemory(), restored: restored)
        around.cancelWake()
    }

    /// One look and one decision. Returns the seconds to wait before the next.
    @discardableResult
    package func tick(_ event: EngineEvent = .tick) -> TimeInterval {
        let sample = source.sample()
        lookForApp()
        guard let controller else { return handsOff(sample, .unsupported) }
        guard let settings = state.settings, !isBeingRemoved, state.appIsGone != true else {
            engine.letGo(controller.observe(), canCutAdapter: canCutAdapter).forEach { controller.run($0) }
            return min(handsOff(sample, .helperMissing), engine.wanted == ControlState() ? 10 : 2)
        }
        let others = look()
        let out = engine.step(EngineInput(
            now: around.now(), uptime: around.uptime(), sample: sample, settings: settings, mode: state.mode,
            rules: state.rules, observed: controller.observe(), canCutAdapter: canCutAdapter,
            conflicts: others.names, macOSWantsFull: others.wantsFull,
            mayChargeAsleep: sample.map { mayChargeAsleep($0, settings, event) } ?? false, event: event))
        wantedCharge = out.wantsCharge
        keepAwake(out.keepsAwake)
        for command in out.commands {
            controller.run(command)
            if command != .ledSystem, command != .ledGreen { lastCommand = command }
        }
        if out.mode != state.mode || engine.memory != state.engine {
            state.mode = out.mode
            state.engine = engine.memory
            store.save(state)
        }
        if let reading = sample?.reading ?? status?.reading { publish(reading, out, lidClosed: sample?.lidClosed == true) }
        if let reading = sample?.reading {
            for kind in out.events {
                history.add(BatteryEvent(
                    date: reading.date, kind: kind, level: reading.level, temperatureC: reading.temperatureC))
            }
            updateLowPowerMode(reading)
            noteSleep(reading, out, enabled: settings.enabled, isOthersDoing: !others.names.isEmpty || others.wantsFull)
        }
        bookFloorWake(sample?.reading, floor: settings.safeFloor)
        return out.nextCheck
    }

    /// Nobody can stop a charge in sleep when a booked wake does not come. Then the user hears of it after waking.
    private func noteSleep(_ reading: BatteryReading, _ out: EngineOutput, enabled: Bool, isOthersDoing: Bool) {
        if engine.isAsleep {
            let mayPass = !enabled || out.mode == .chargeToFull || engine.memory.restingAtFull
            sleepStart = sleepStart ?? (reading.level, out.limit, mayPass)
            return
        }
        guard let start = sleepStart else { return }
        sleepStart = nil
        let highest = Double(max(start.limit, out.limit)) + 1
        guard !start.mayPass, !isOthersDoing, start.level <= highest, reading.level > highest else { return }
        state.passedLimitAsleepAt = around.now()
        store.save(state)
        history.add(BatteryEvent(
            date: reading.date, kind: .cutoffFailed, level: reading.level, temperatureC: reading.temperatureC))
        status?.passedLimitAsleepAt = state.passedLimitAsleepAt
    }

    /// Below the floor charging is allowed whatever happens, so also when macOS refuses the wake or it never comes.
    private func bookFloorWake(_ reading: BatteryReading?, floor: Int) {
        guard engine.chargesFromFloorAsleep, reading?.adapterConnected != false else {
            // Only once awake: macOS cancels all wakes, and in sleep one of them may end a charging step.
            if !engine.isAsleep, floorWake != nil { cancelWakes() }
            return
        }
        guard around.now() >= floorWake ?? .distantPast else { return }
        // Without a reading the wake comes soon, to look again.
        let enough = reading.flatMap {
            SleepCharging.secondsToLimit(
                $0, level: Double(floor) + HoldEngine.floorRelease, highestWatts: state.highestWatts ?? 0)
        }
        let date = around.now().addingTimeInterval(min(max(enough ?? 0, 120), 900))
        if around.scheduleWake(date) { floorWake = date }
    }

    private func cancelWakes() {
        floorWake = nil
        around.cancelWake()
    }

    private func handsOff(_ sample: HardwareSample?, _ phase: ChargePhase) -> TimeInterval {
        keepAwake(false)
        if let reading = sample?.reading { publish(reading, phase: phase) }
        return 10
    }

    /// Makes the keys safe for sleep and waits until they and the current show it. A refused
    /// write is repeated here, because nobody can repeat it once the Mac sleeps. Returns the seconds to wait before the
    /// next look: the clock of a timer stands still in sleep, and a wake may last only two seconds.
    @discardableResult
    package func prepareForSleep(wait: (TimeInterval) -> Void) -> TimeInterval {
        tick(.willSleep)
        for waited in 0..<Self.longestSleepProofWhileCut {
            guard let now = controller?.observe() else { break }
            if waited >= Self.longestSleepProof, now.adapterConnected != false { break }
            let wanted = engine.wanted
            let isSet = (wanted.chargingAllowed == nil || now.chargingAllowed == wanted.chargingAllowed)
                && (wanted.adapterConnected == nil || now.adapterConnected == wanted.adapterConnected || !canCutAdapter)
            let flows = wanted.chargingAllowed == false && (source.sample()?.reading.currentMA ?? 0) > CutoffProof.noiseMA
            if isSet, !flows { break }
            wait(1)
            tick()
        }
        return 1
    }

    package func run(_ command: HelperCommand) {
        switch command {
        case .apply(let settings): state.settings = settings
        case .setMode(let mode): state.mode = mode
        case .saveRules(let rules): state.rules = rules
        case .setLowPowerMode(let level): state.lowPowerModeBelow = level
        case .retry:
            // The user may have closed the other app a moment ago.
            conflicts = nil
            tick(.retry)
        case .prepareForRemoval:
            removalUntil = around.uptime() + Self.removalWindow
            engine = HoldEngine(memory: engine.memory, restored: shutDown())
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

    package func history(samplesSince: Date, eventsSince: Date) -> HistoryPage {
        let oldest = around.now().addingTimeInterval(-Self.historyWindow)
        return HistoryPage(
            samples: history.samples(since: max(samplesSince, oldest)), events: history.events(since: max(eventsSince, oldest)))
    }

    /// Awet.app itself is talking to the helper from this place.
    package func appIsHere(_ path: String) {
        let wasMissing = missingLooks > 0 || state.appIsGone == true
        missingLooks = 0
        guard AppPresence.isLasting(path) else {
            // The old place is gone and this one goes with the next quit, so there is no place to watch.
            guard wasMissing else { return }
            state.appPath = nil
            state.appIsGone = nil
            store.save(state)
            return
        }
        guard state.appPath != path || state.appIsGone == true else { return }
        let known = [state.appPath].compactMap { $0 } + (state.otherAppPaths ?? [])
        state.appPath = path
        state.otherAppPaths = Array(known.filter { $0 != path }.prefix(Self.placesKept))
        state.appIsGone = nil
        store.save(state)
    }

    private func lookForApp() {
        guard let path = state.appPath, around.uptime() >= nextAppLook else { return }
        nextAppLook = around.uptime() + Self.appInterval
        let found = around.findApp(path)
        // The copy that talked last was thrown away; one that talked before may still be there.
        if found == .missing, let other = state.otherAppPaths?.first(where: { around.findApp($0) != .missing }) {
            missingLooks = 0
            if around.findApp(other) == .present { appIsHere(other) }
            return
        }
        switch found {
        case .unknown: missingLooks = 0
        case .present: appIsHere(path)
        case .missing:
            missingLooks += 1
            guard missingLooks >= Self.looksBeforeGone else { return }
            shouldLeave = true
            guard state.appIsGone != true else { return }
            state.appIsGone = true
            store.save(state)
        }
    }

    private var canCutAdapter: Bool { controller?.hardware.adapter != nil }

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

    private func publish(_ reading: BatteryReading, _ out: EngineOutput, lidClosed: Bool) {
        publish(reading, phase: out.phase, limit: out.limit, resume: out.resume, average: out.averageWatts)
        if case .holding(let at) = out.phase, at > out.limit, lidClosed, canCutAdapter { status?.waitsForLid = true }
    }

    private func publish(
        _ reading: BatteryReading, phase: ChargePhase, limit: Int? = nil, resume: Int? = nil, average: Double? = nil
    ) {
        let settings = state.settings ?? ChargeSettings()
        let limit = limit ?? settings.limit
        var next = BatteryStatus(
            reading: reading, phase: phase, mode: state.mode, effectiveLimit: limit,
            effectiveResume: resume ?? settings.resume, averageBatteryWatts: average)
        next.limitReachedAt = LimitForecast.date(for: next)
        next.shownPercentIsBehind = reading.percent > limit && reading.level < Double(limit) ? true : nil
        next.passedLimitAsleepAt = state.passedLimitAsleepAt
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

    private func mayChargeAsleep(_ sample: HardwareSample, _ settings: ChargeSettings, _ event: EngineEvent) -> Bool {
        let reading = sample.reading
        if reading.batteryWatts > (state.highestWatts ?? 0) + 1 {
            state.highestWatts = reading.batteryWatts
            store.save(state)
        }
        let rule = RuleSchedule.active(state.rules, at: around.now(), calendar: .current)
        // The engine stops up to 2% early, so a step must end there too.
        let level = Double(RuleSchedule.effective(settings, rule: rule).limit) - HoldEngine.widestMargin
        let may = sleepCharging.mayCharge(
            SleepCharging.Situation(
                now: around.now(), isAsleep: event == .willSleep || !sample.isFullyAwake || (engine.isAsleep && event != .didWake),
                lidClosed: sample.lidClosed, pluggedIn: reading.adapterConnected, wantsCharge: wantedCharge,
                secondsToLimit: SleepCharging.secondsToLimit(reading, level: level, highestWatts: state.highestWatts ?? 0),
                wokenByTimer: around.wokenByTimer(), system: around.system),
            requested: store.wantsSleepCharging, schedule: around.scheduleWake, cancel: cancelWakes)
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
