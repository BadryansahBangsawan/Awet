import AwetCore
import Foundation

/// Decides, from one look at the battery at a time, what the charge controls should be and what is true now.
/// Pure: same inputs, same answer. It never claims a hold that the measured current does not show.
package struct HoldEngine: Sendable {
    /// Above the limit by more than this, the battery is drained back. Less is left alone to save wear.
    private static let deadBand = 1.0
    static let widestMargin = 1.5
    /// Repeats of the stop command, about 40 s, before the adapter is cut.
    private static let attemptsBeforeCut = 5
    private static let brokenStopRange = 5
    private static let unreadableAfter: TimeInterval = 10
    /// The plug can look absent for a moment after the adapter is connected again.
    private static let reconnectGrace: TimeInterval = 10
    private static let cutPause: TimeInterval = 600
    private static let floorRelease = 5.0

    private enum Goal: Equatable { case charge(to: Int), hold, heat, pace, adapterOnly, batteryOnly, drain, unplugged }
    private struct Target: Equatable { var charging: Bool; var adapter: Bool }

    private var filling: Bool?
    private var drainEnd: Double?
    private var belowFloor = false
    private var hot = false
    /// Charged to full on request: stay there instead of draining back to the limit.
    private var restingAtFull = false
    private var lastLimit: Int?
    private var lastRule: UUID?
    private var wasPluggedIn: Bool?
    private var sleepingSince: TimeInterval?
    private var budget: WattBudget?
    private var proof: CutoffProof?
    private var stopIsBroken = false
    private var reportedFailure = false
    private var reportedCalibration = false
    private var wasHeld = false
    private var target: Target?
    private var led: ChargeCommand?
    private var reconnectedAt = -Double.infinity
    private var noCutBefore = -Double.infinity
    private var unreadableSince: TimeInterval?
    private var lastUptime: TimeInterval?
    private var foreignChanges: [TimeInterval] = []
    /// Stop this far below the limit, so the charge that still flows in lands on the limit. Learned from each stop.
    private var margin = 0.5
    private var levelAtStop: Double?
    private var lastGoal: Goal?
    private var limitPending = false
    /// Since when this charge has kept the Mac awake, and for how long it may.
    private var vigil: (since: TimeInterval, seconds: TimeInterval)?

    package var isAsleep: Bool { sleepingSince != nil }

    package init() {}

    package mutating func step(_ input: EngineInput) -> EngineOutput {
        let rule = RuleSchedule.active(input.rules, at: input.now, calendar: input.calendar)
        let settings = RuleSchedule.effective(input.settings, rule: rule)
        var out = EngineOutput(
            phase: .unreadable, mode: input.mode, limit: settings.limit, resume: settings.resume, nextCheck: 10)
        if rule?.id != lastRule, rule != nil { out.events.append(.ruleStarted) }
        lastRule = rule?.id
        let dt = lastUptime.map { max(0, input.uptime - $0) } ?? 0
        lastUptime = input.uptime

        if !input.conflicts.isEmpty {
            out.commands = release()
            out.phase = .conflict(input.conflicts)
            return out
        }
        guard let sample = input.sample else {
            let since = unreadableSince ?? input.uptime
            unreadableSince = since
            if input.uptime - since >= Self.unreadableAfter { out.commands = release() }
            vigil = nil
            out.nextCheck = 2
            return out
        }
        unreadableSince = nil
        note(input.event, at: input.uptime, isFullyAwake: sample.isFullyAwake)

        let goal = decide(input, sample.reading, settings, dt: dt, &out)
        out.averageWatts = budget?.averageWatts
        steer(to: goal, input, sample, &out)
        out.wantsCharge = goal == .charge(to: settings.limit) && budget == nil
        out.keepsAwake = keepsAwake(for: goal, sample.reading, settings, input.uptime)
        out.nextCheck = pause(goal, sample.reading, limit: settings.limit)
        return out
    }

    // MARK: What should happen

    private mutating func note(_ event: EngineEvent, at uptime: TimeInterval, isFullyAwake: Bool) {
        switch event {
        case .willSleep: sleepingSince = uptime
        case .didWake:
            sleepingSince = isFullyAwake ? nil : uptime
            proof = nil
            stopIsBroken = false
        case .retry:
            proof = nil
            stopIsBroken = false
            reportedFailure = false
            noCutBefore = -.infinity
        case .tick:
            // A dark wake ends without a warning, so it counts as sleep: nothing may start that needs watching.
            if !isFullyAwake { sleepingSince = sleepingSince ?? uptime }
            // Fully awake a minute after "will sleep": the sleep never came, or its wake message was lost.
            if isFullyAwake, let since = sleepingSince, uptime - since > 60 { sleepingSince = nil }
        }
    }

    private mutating func decide(
        _ input: EngineInput, _ reading: BatteryReading, _ settings: ChargeSettings, dt: TimeInterval,
        _ out: inout EngineOutput
    ) -> Goal {
        let level = reading.level
        let limit = settings.limit
        let pluggedIn = reading.adapterConnected || input.uptime - reconnectedAt < Self.reconnectGrace
        if let before = wasPluggedIn, before != pluggedIn { out.events.append(pluggedIn ? .plugged : .unplugged) }
        if pluggedIn, wasPluggedIn == false { stopIsBroken = false }
        wasPluggedIn = pluggedIn

        if level < Double(settings.safeFloor) { belowFloor = true }
        if level >= Double(settings.safeFloor) + Self.floorRelease { belowFloor = false }
        updateFilling(level: level, settings: settings, reading: reading)
        updateHeat(reading.temperatureC, settings)
        updateBudget(reading, settings, input, dt: dt, pluggedIn: pluggedIn)
        if level <= Double(limit) { restingAtFull = false }

        if belowFloor {
            if out.mode == .batteryOnly { out.mode = .normal }
            drainEnd = nil
            return pluggedIn ? .charge(to: limit) : .unplugged
        }
        if out.mode == .batteryOnly { return .batteryOnly }
        guard pluggedIn else {
            if out.mode == .chargeToFull { out.mode = .normal }
            restingAtFull = false
            if drainEnd != nil {
                drainEnd = nil
                noCutBefore = input.uptime + Self.cutPause
            }
            return .unplugged
        }
        if out.mode == .adapterOnly { return .adapterOnly }
        if out.mode == .chargeToFull {
            guard Self.isFull(reading) else { return hot ? .heat : budget?.isResting == true ? .pace : .charge(to: 100) }
            out.mode = .normal
            out.events.append(.chargedToFull)
            restingAtFull = true
        }
        guard settings.enabled else { return .charge(to: 100) }

        if let end = drainEnd, level <= end {
            drainEnd = nil
            if stopIsBroken { filling = true }
        }
        if drainEnd == nil, level > Double(limit) + Self.deadBand, !restingAtFull, mayCut(input) {
            drainEnd = Double(limit)
        }
        if drainEnd != nil {
            if mayCut(input) { return .drain }
            drainEnd = nil
        }
        if filling != true || restingAtFull { return .hold }
        if hot { return .heat }
        return budget?.isResting == true ? .pace : .charge(to: limit)
    }

    /// True while a sleeping Mac would stay below the limit. A charge that may run to full goes on in sleep by itself.
    private mutating func keepsAwake(
        for goal: Goal, _ reading: BatteryReading, _ settings: ChargeSettings, _ uptime: TimeInterval
    ) -> Bool {
        let target: Int
        switch goal {
        case .charge(let to): target = to
        // Both rest only until the charge goes on.
        case .pace, .heat: target = settings.limit
        case .hold, .adapterOnly, .batteryOnly, .drain, .unplugged:
            vigil = nil
            return false
        }
        if sleepingSince != nil || (goal == .charge(to: 100) && budget == nil) { return false }
        let current = vigil
            ?? (uptime, KeepAwakeLimit.seconds(for: reading, limit: target, cap: settings.maxBatteryWatts))
        vigil = current
        return uptime - current.since < current.seconds
    }

    private func mayCut(_ input: EngineInput) -> Bool {
        input.canCutAdapter && input.sample?.lidClosed == false && sleepingSince == nil && input.uptime >= noCutBefore
            && !input.macOSWantsFull
    }

    private mutating func updateFilling(level: Double, settings: ChargeSettings, reading: BatteryReading) {
        let limit = settings.limit
        let atLimit = limit == 100 ? Self.isFull(reading) : level >= Double(limit) - margin
        if atLimit {
            filling = false
        } else if filling == nil || level <= Double(settings.resume) || limit > (lastLimit ?? limit) {
            filling = true
        }
        if limit != lastLimit {
            drainEnd = nil
            vigil = nil
        }
        lastLimit = limit
    }

    private mutating func updateHeat(_ celsius: Double, _ settings: ChargeSettings) {
        if !settings.heatHoldEnabled || !settings.enabled || celsius <= settings.heatReleaseC {
            hot = false
        } else if celsius >= settings.heatLimitC {
            hot = true
        }
    }

    private mutating func updateBudget(
        _ reading: BatteryReading, _ settings: ChargeSettings, _ input: EngineInput, dt: TimeInterval, pluggedIn: Bool
    ) {
        guard settings.enabled, let cap = settings.maxBatteryWatts else {
            budget = nil
            return
        }
        var next = budget ?? WattBudget()
        next.advance(
            to: input.uptime, after: dt, watts: reading.batteryWatts, cap: cap,
            charging: pluggedIn && target?.charging == true)
        budget = next
    }

    /// macOS shows 100 from about 99.0 on, so a taper to nothing is needed as well.
    private static func isFull(_ reading: BatteryReading) -> Bool {
        reading.level >= 99.9 || (reading.percent >= 100 && reading.currentMA <= CutoffProof.noiseMA)
    }

    // MARK: Making it so, and checking that it is

    private mutating func steer(to wanted: Goal, _ input: EngineInput, _ sample: HardwareSample, _ out: inout EngineOutput) {
        var goal = wanted
        var next = controls(for: goal, input)
        watchForeignChanges(input)
        var resend = track(next, sample, input.uptime)

        if case .hold = goal, let proof, proof.isFlowing, proof.attempts >= (stopIsBroken ? 1 : Self.attemptsBeforeCut),
           sample.reading.level >= Double(out.limit) - margin, mayCut(input) {
            stopIsBroken = true
            // The adapter is the only control left, so go down a few percent instead of switching it every minute.
            drainEnd = Double(max(out.resume, out.limit - Self.brokenStopRange))
            goal = .drain
            next = controls(for: goal, input)
            resend = track(next, sample, input.uptime)
        }
        out.phase = phase(for: goal, input, out)
        let failed = out.phase == .stillCharging && (proof?.attempts ?? 0) >= Self.attemptsBeforeCut
        if failed, !reportedFailure { out.events.append(.cutoffFailed) }
        if failed { reportedFailure = true }
        report(goal, sample.reading, &out)
        out.commands = commands(from: input.observed, to: next, resend: resend, led: isGreen(goal) ? .ledGreen : .ledSystem)
        if target?.adapter == false, next.adapter { reconnectedAt = input.uptime }
        target = next
    }

    private func controls(for goal: Goal, _ input: EngineInput) -> Target {
        if sleepingSince != nil {
            // Nobody watches while the Mac sleeps: only a charge that may run to full goes on, and the adapter stays in.
            guard case .charge(let to) = goal else { return Target(charging: goal == .unplugged, adapter: true) }
            return Target(charging: belowFloor || to == 100 || (input.mayChargeAsleep && budget == nil), adapter: true)
        }
        switch goal {
        case .charge: return Target(charging: true, adapter: true)
        case .unplugged: return Target(charging: belowFloor || filling == true, adapter: true)
        case .hold, .heat, .pace, .adapterOnly: return Target(charging: false, adapter: true)
        // `noCutBefore` guards the automatic drain against flapping; a cut the user asked for does not wait for it.
        case .batteryOnly: return Target(charging: false, adapter: !(input.canCutAdapter && input.sample?.lidClosed == false))
        case .drain: return Target(charging: false, adapter: false)
        }
    }

    /// Starts, continues or ends the proof that a stop works. True when the command must be repeated.
    private mutating func track(_ next: Target, _ sample: HardwareSample, _ uptime: TimeInterval) -> Bool {
        guard !next.charging else {
            proof = nil
            wasHeld = false
            reportedFailure = false
            levelAtStop = nil
            return false
        }
        if target != next || proof == nil {
            if target?.charging == true, sample.reading.currentMA > CutoffProof.noiseMA { levelAtStop = sample.reading.level }
            proof = CutoffProof(at: uptime)
            return target == next
        }
        let resend = proof?.observe(
            currentMA: sample.reading.currentMA, measuredAt: sample.currentMeasuredAt, now: uptime) ?? false
        if proof?.isHeld == true {
            wasHeld = true
            reportedFailure = false
            if next.adapter { stopIsBroken = false }
            if let start = levelAtStop {
                margin = min(max(sample.reading.level - start + 0.3, 0.3), Self.widestMargin)
                levelAtStop = nil
            }
        }
        return resend
    }

    private func phase(for goal: Goal, _ input: EngineInput, _ out: EngineOutput) -> ChargePhase {
        let reading = input.sample?.reading
        let flowing = (proof?.isFlowing ?? false)
            || (proof?.isHeld != true && (reading?.currentMA ?? 0) > CutoffProof.noiseMA)
        if goal != .unplugged, proof != nil, flowing {
            if input.macOSWantsFull, (proof?.attempts ?? 0) > 0 { return .calibrating }
            let settling = !wasHeld && (proof?.attempts ?? 0) < Self.attemptsBeforeCut && !stopIsBroken
            return settling ? .charging(to: out.limit) : .stillCharging
        }
        if foreignChanges.count >= 3 { return .conflict(["Aplikasi lain"]) }
        switch goal {
        case .unplugged: return .unplugged
        case .charge(let to): return .charging(to: to)
        case .hold:
            let level = reading?.level ?? Double(out.limit)
            return .holding(at: level > Double(out.limit) + Self.deadBand ? Int(level.rounded()) : out.limit)
        case .heat: return .heatPaused(temperatureC: reading?.temperatureC ?? 0)
        case .pace: return .pacing(watts: input.settings.normalized.maxBatteryWatts ?? 0)
        case .adapterOnly: return .adapterOnly
        case .batteryOnly: return controls(for: goal, input).adapter ? .adapterOnly : .batteryOnly
        case .drain: return .drainingToLimit(out.limit)
        }
    }

    private mutating func report(_ goal: Goal, _ reading: BatteryReading, _ out: inout EngineOutput) {
        if out.phase == .calibrating, !reportedCalibration { out.events.append(.calibration) }
        reportedCalibration = out.phase == .calibrating
        if goal != lastGoal {
            if goal == .heat { out.events.append(.heatPaused) }
            if case .charge = goal, lastGoal == .hold || lastGoal == .drain { out.events.append(.resumed) }
        }
        lastGoal = goal
        let held = goal == .hold && proof?.isHeld == true && !restingAtFull
        if held, limitPending { out.events.append(.limitReached) }
        limitPending = held ? false : filling == true ? true : limitPending
    }
    private func isGreen(_ goal: Goal) -> Bool { goal == .hold && proof?.isHeld == true && sleepingSince == nil }

    // MARK: Commands

    private mutating func watchForeignChanges(_ input: EngineInput) {
        foreignChanges.removeAll { input.uptime - $0 > 600 }
        guard let target, input.event != .didWake, sleepingSince == nil else { return }
        let changed = (input.observed.chargingAllowed.map { $0 != target.charging } ?? false)
            || (input.observed.adapterConnected.map { $0 != target.adapter } ?? false)
        if changed { foreignChanges.append(input.uptime) }
    }

    private mutating func commands(
        from observed: ControlState, to next: Target, resend: Bool, led wantedLED: ChargeCommand
    ) -> [ChargeCommand] {
        var list: [ChargeCommand] = []
        // The adapter goes back in before charging changes, so a refused write never leaves the Mac without power.
        if next.adapter != (observed.adapterConnected ?? target?.adapter) || (resend && !next.adapter) {
            list.append(next.adapter ? .connectAdapter : .cutAdapter)
        }
        if next.charging != (observed.chargingAllowed ?? target?.charging) || (resend && !next.charging) {
            list.append(next.charging ? .allowCharging : .stopCharging)
        }
        if led != wantedLED {
            list.append(wantedLED)
            led = wantedLED
        }
        return list
    }

    /// Gives control back to macOS once, then stays out of the way.
    private mutating func release() -> [ChargeCommand] {
        guard target != nil || led != nil else { return [] }
        target = nil
        led = nil
        proof = nil
        drainEnd = nil
        filling = nil
        vigil = nil
        foreignChanges = []
        return [.connectAdapter, .allowCharging, .ledSystem]
    }

    private func pause(_ goal: Goal, _ reading: BatteryReading, limit: Int) -> TimeInterval {
        if let proof, !proof.isHeld, goal != .unplugged { return 1 }
        // A dark wake lasts seconds, so look often.
        if sleepingSince != nil { return 2 }
        switch goal {
        case .unplugged: return 30
        case .charge: return budget != nil || reading.level > Double(limit) - 3 ? 2 : 5
        case .pace: return 2
        case .hold, .heat, .adapterOnly, .batteryOnly, .drain: return 5
        }
    }
}
