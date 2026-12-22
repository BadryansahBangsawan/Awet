import AwetCore
import Foundation

/// Decides, from one look at the battery at a time, what the charge controls should be and what is true now.
/// Pure: same inputs, same answer. It never claims a hold that the measured current does not show.
package struct HoldEngine: Sendable {
    /// Above the limit by more than this, the battery is drained back. Less is left alone to save wear.
    private static let deadBand = 1.0
    /// The early stop, in percent: at least room for one late look, at most what is worth giving up.
    private static let smallestMargin = 0.3
    static let widestMargin = 2.0
    /// Assumed until this Mac has shown how long a stop takes. Too long only means a first stop that is early.
    private static let unknownStopSeconds = 45.0
    private static let longestStopSeconds = 90.0
    /// The engine looks every two seconds near the limit.
    private static let lookSeconds = 3.0
    /// Repeats of the stop command, about 80 s, before it counts as failed. A healthy stop can take 56 s.
    private static let attemptsBeforeFailure = 6
    /// About 20 s, for a battery that is already past the limit by `urgentExcess`.
    private static let attemptsBeforeUrgentCut = 4
    private static let urgentExcess = 0.5
    private static let brokenStopRange = 5
    /// Seconds of failed reads before control goes back to macOS. A dark wake is over before the longer one.
    private static let unreadableAfter: TimeInterval = 10
    private static let unreadableAfterAsleep: TimeInterval = 60
    private static let trickleSeconds: TimeInterval = 60
    private static let longestResend: TimeInterval = 300
    /// The plug can look absent for a moment after the adapter is connected again.
    private static let reconnectGrace: TimeInterval = 10
    private static let cutPause: TimeInterval = 600
    static let floorRelease = 5.0
    private static let stillFull = 98.0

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
    /// Seconds of failed reads in a row, counted only while the engine runs.
    private var unreadableFor: TimeInterval?
    private var lastUptime: TimeInterval?
    private var foreignChanges: [TimeInterval] = []
    /// The keys were seen as wanted, so a difference now is somebody else's doing and not a refused write.
    private var targetWasSeen = false
    /// The next time a key with an unknown value is written again.
    private var unknownRetry: (at: TimeInterval, gap: TimeInterval)?
    /// Seconds from a stop until no current flows, learned from each stop. nil until the first one.
    private var stopSeconds: Double?
    private var stopSentAt: TimeInterval?
    /// Percent per second at the last charging current.
    private var chargeRate = 0.0
    /// The percentage of macOS is above the limit, but the battery went down to the resume level: only the raw level counts.
    private var ignoresShown = false
    /// Since when nothing holds the charge back.
    private var allowedSince: TimeInterval?
    /// The keys may still hold a stop or a cut that must be taken back.
    private var owesNormal: Bool
    private var lastGoal: Goal?
    private var limitPending = false
    /// Since when this charge has kept the Mac awake, and for how long it may.
    private var vigil: (since: TimeInterval, seconds: TimeInterval)?

    package var isAsleep: Bool { sleepingSince != nil }
    /// A nearly empty battery charges during sleep, and only a wake can end that at the limit.
    package var chargesFromFloorAsleep: Bool { isAsleep && belowFloor && target?.charging == true }

    /// `restored` is false when the keys could not be put back to normal before this engine started.
    package init(memory: EngineMemory = EngineMemory(), restored: Bool = true) {
        stopSeconds = memory.stopSeconds.map { min(max($0, 0), Self.longestStopSeconds) }
        restingAtFull = memory.restingAtFull
        filling = memory.filling
        lastLimit = memory.limit
        owesNormal = !restored
    }

    package var memory: EngineMemory {
        EngineMemory(stopSeconds: stopSeconds, restingAtFull: restingAtFull, filling: filling, limit: lastLimit)
    }

    /// What the keys should say now. nil where the engine has no wish.
    package var wanted: ControlState {
        if let target { return ControlState(chargingAllowed: target.charging, adapterConnected: target.adapter) }
        return owesNormal ? ControlState(chargingAllowed: true, adapterConnected: true) : ControlState()
    }

    package mutating func step(_ input: EngineInput) -> EngineOutput {
        let rule = RuleSchedule.active(input.rules, at: input.now, calendar: input.calendar)
        let settings = RuleSchedule.effective(input.settings, rule: rule)
        var out = EngineOutput(
            phase: .unreadable, mode: input.mode, limit: settings.limit, resume: settings.resume, nextCheck: 10)
        if rule?.id != lastRule, rule != nil { out.events.append(.ruleStarted) }
        lastRule = rule?.id
        let dt = lastUptime.map { max(0, input.uptime - $0) } ?? 0
        lastUptime = input.uptime

        note(input.event, at: input.uptime, isFullyAwake: input.sample?.isFullyAwake)
        if !input.conflicts.isEmpty {
            vigil = nil
            out.commands = letGo(input.observed, canCutAdapter: input.canCutAdapter)
            out.phase = .conflict(input.conflicts)
            if owesNormal { out.nextCheck = 2 }
            return out
        }
        guard let sample = input.sample else {
            out.commands = withoutReading(input, dt: dt)
            out.nextCheck = 2
            return out
        }
        unreadableFor = nil
        noteCharge(input, sample.reading)

        let goal = decide(input, sample.reading, settings, dt: dt, &out)
        out.averageWatts = budget?.averageWatts
        steer(to: goal, input, sample, &out)
        out.wantsCharge = goal == .charge(to: settings.limit) && budget == nil
        out.keepsAwake = keepsAwake(for: goal, sample.reading, settings, input.uptime)
        out.nextCheck = pause(goal, sample.reading, limit: settings.limit)
        return out
    }

    // MARK: What should happen

    /// `isFullyAwake` is nil when it could not be read. Then a sleep goes on.
    private mutating func note(_ event: EngineEvent, at uptime: TimeInterval, isFullyAwake: Bool?) {
        switch event {
        case .willSleep: sleepingSince = uptime
        case .didWake:
            if let isFullyAwake { sleepingSince = isFullyAwake ? nil : uptime }
            unreadableFor = nil
            proof = nil
            stopIsBroken = false
        case .retry:
            proof = nil
            stopIsBroken = false
            reportedFailure = false
            noCutBefore = -.infinity
        case .tick:
            // A dark wake ends without a warning, so it counts as sleep: nothing may start that needs watching.
            if isFullyAwake == false { sleepingSince = sleepingSince ?? uptime }
            // Fully awake a minute after "will sleep": the sleep never came, or its wake message was lost.
            if isFullyAwake == true, let since = sleepingSince, uptime - since > 60 { sleepingSince = nil }
        }
    }

    private mutating func noteCharge(_ input: EngineInput, _ reading: BatteryReading) {
        if reading.currentMA > CutoffProof.noiseMA {
            chargeRate = Double(reading.currentMA) / Double(max(1, reading.rawMaxMAh)) / 36
        }
        let flowsFreely = input.observed.chargingAllowed == true && input.observed.adapterConnected != false
            && reading.adapterConnected
        allowedSince = flowsFreely ? allowedSince ?? input.uptime : nil
    }

    /// Nothing can be decided without a reading. A short gap changes nothing; a long one gives control back. Only sleep
    /// does not wait: the charge stops unless it was free to run to full or the battery was nearly empty.
    private mutating func withoutReading(_ input: EngineInput, dt: TimeInterval) -> [ChargeCommand] {
        let seconds = unreadableFor.map { $0 + min(dt, 5) } ?? 0
        unreadableFor = seconds
        guard seconds < (isAsleep ? Self.unreadableAfterAsleep : Self.unreadableAfter) else {
            return letGo(input.observed, canCutAdapter: input.canCutAdapter)
        }
        guard isAsleep else { return [] }
        let next = lastGoal.map { controls(for: $0, input) } ?? Target(charging: belowFloor, adapter: true)
        let list = commands(input, to: next, resend: false, led: .ledSystem)
        if target != next { proof = nil }
        target = next
        return list
    }

    private mutating func decide(
        _ input: EngineInput, _ reading: BatteryReading, _ settings: ChargeSettings, dt: TimeInterval,
        _ out: inout EngineOutput
    ) -> Goal {
        let level = reading.level
        let limit = settings.limit
        let pluggedIn = reading.adapterConnected || input.uptime - reconnectedAt < Self.reconnectGrace
        let isFirstLook = wasPluggedIn == nil
        if let before = wasPluggedIn, before != pluggedIn { out.events.append(pluggedIn ? .plugged : .unplugged) }
        if pluggedIn, wasPluggedIn == false { stopIsBroken = false }
        wasPluggedIn = pluggedIn

        if level < Double(settings.safeFloor) { belowFloor = true }
        if level >= Double(settings.safeFloor) + Self.floorRelease { belowFloor = false }
        updateFilling(settings: settings, reading: reading, input.uptime)
        updateHeat(reading.temperatureC, settings)
        updateBudget(reading, settings, input, dt: dt, pluggedIn: pluggedIn)
        // Clearly below full at the first look: it was unplugged while no helper was running.
        if level <= Double(limit) || (isFirstLook && level < Self.stillFull) { restingAtFull = false }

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
            guard isFull(reading, input.uptime) else { return hot ? .heat : budget?.isResting == true ? .pace : .charge(to: 100) }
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

    /// Stop this far below the limit, so the charge that still flows in lands on it.
    private func margin(limit: Int, resume: Int) -> Double {
        let late = chargeRate * ((stopSeconds ?? Self.unknownStopSeconds) + Self.lookSeconds)
        return min(max(late, Self.smallestMargin), Self.widestMargin, Double(limit - resume) - 0.2)
    }

    private mutating func updateFilling(settings: ChargeSettings, reading: BatteryReading, _ uptime: TimeInterval) {
        let limit = settings.limit, level = reading.level
        // macOS may show an old, higher number. Then stop as well, so it does not climb past the limit on screen, but
        // never let it keep the battery from refilling.
        if limit != lastLimit || reading.percent <= limit { ignoresShown = false }
        if level <= Double(settings.resume) { ignoresShown = true }
        let showsMore = limit < 100 && reading.percent > limit && !ignoresShown
        let atLimit = limit == 100 ? isFull(reading, uptime) : level >= Double(limit) - margin(limit: limit, resume: settings.resume)
        if atLimit || showsMore {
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
        // Awake it looks at least twice a minute. A longer gap was a sleep, and what flowed then is not known.
        next.advance(
            to: input.uptime, after: min(dt, 60), watts: reading.batteryWatts, cap: cap,
            charging: pluggedIn && target?.charging == true)
        budget = next
    }

    /// macOS shows 100 from about 99.0 on, and longer after a sleep, so a taper to nothing is needed as well. Far from
    /// full, no current counts only after the charge was free to flow for a while.
    private func isFull(_ reading: BatteryReading, _ uptime: TimeInterval) -> Bool {
        if reading.level >= 99.9 { return true }
        guard reading.percent >= 100, reading.currentMA <= CutoffProof.noiseMA else { return false }
        return reading.level >= 99 || allowedSince.map { uptime - $0 >= Self.trickleSeconds } ?? false
    }

    // MARK: Making it so, and checking that it is

    private mutating func steer(to wanted: Goal, _ input: EngineInput, _ sample: HardwareSample, _ out: inout EngineOutput) {
        var goal = wanted
        var next = controls(for: goal, input)
        watchForeignChanges(input)
        let isFirstStop = stopSeconds == nil
        var resend = track(next, input, sample)

        let level = sample.reading.level, early = margin(limit: out.limit, resume: out.resume)
        if case .hold = goal, let proof, proof.isFlowing, proof.attempts >= attemptsBeforeCut(level: level, limit: out.limit),
           level >= Double(out.limit) - early, mayCut(input) {
            stopIsBroken = true
            // The adapter is the only control left, so go down a few percent instead of switching it every minute.
            drainEnd = Double(max(out.resume, out.limit - Self.brokenStopRange))
            goal = .drain
            next = controls(for: goal, input)
            resend = track(next, input, sample)
        }
        // The first stop is early because its delay was a guess. Now it is known, so fill the rest.
        if goal == .hold, isFirstStop, stopSeconds != nil, !restingAtFull, level < Double(out.limit) - early - 0.5 {
            filling = true
        }
        out.phase = phase(for: goal, input, out)
        let failed = out.phase == .stillCharging && (proof?.attempts ?? 0) >= Self.attemptsBeforeFailure
        if failed, !reportedFailure { out.events.append(.cutoffFailed) }
        if failed { reportedFailure = true }
        report(goal, sample.reading, &out)
        out.commands = commands(input, to: next, resend: resend, led: isGreen(goal) ? .ledGreen : .ledSystem)
        if target?.adapter == false, next.adapter { reconnectedAt = input.uptime }
        target = next
    }

    private func attemptsBeforeCut(level: Double, limit: Int) -> Int {
        if stopIsBroken { return 1 }
        return level > Double(limit) + Self.urgentExcess ? Self.attemptsBeforeUrgentCut : Self.attemptsBeforeFailure
    }

    private func controls(for goal: Goal, _ input: EngineInput) -> Target {
        if sleepingSince != nil {
            // Nobody watches while the Mac sleeps: only a charge that may run to full goes on, and the adapter stays in.
            switch goal {
            case .charge(let to):
                return Target(charging: belowFloor || (budget == nil && (to == 100 || input.mayChargeAsleep)), adapter: true)
            // A plug that does not wake the Mac must not start a charge from just below the limit.
            case .unplugged: break
            default: return Target(charging: false, adapter: true)
            }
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
    private mutating func track(_ next: Target, _ input: EngineInput, _ sample: HardwareSample) -> Bool {
        let uptime = input.uptime
        guard !next.charging else {
            proof = nil
            wasHeld = false
            reportedFailure = false
            stopSentAt = nil
            return false
        }
        if target?.charging == true, sample.reading.currentMA > CutoffProof.noiseMA { stopSentAt = uptime }
        // The delay counts from the write that took, not from a refused one.
        if stopSentAt != nil, input.observed.chargingAllowed != false { stopSentAt = uptime }
        // Sleep stretches the time, and without the plug the current ends by itself.
        if isAsleep || !sample.reading.adapterConnected { stopSentAt = nil }
        if target != next || proof == nil {
            proof = CutoffProof(at: uptime)
            return target == next
        }
        let resend = proof?.observe(
            currentMA: sample.reading.currentMA, measuredAt: sample.currentMeasuredAt, now: uptime) ?? false
        if proof?.isHeld == true {
            wasHeld = true
            reportedFailure = false
            if next.adapter { stopIsBroken = false }
            if let sent = stopSentAt, next.adapter, let quiet = proof?.quietSince { learn(max(0, quiet - sent)) }
            stopSentAt = nil
        }
        return resend
    }

    /// A slower stop counts at once, a faster one only halfway: one quick stop says little about the next.
    private mutating func learn(_ seconds: Double) {
        let known = stopSeconds ?? seconds
        stopSeconds = min(max(seconds, (known + seconds) / 2).rounded(.up), Self.longestStopSeconds)
    }

    private func phase(for goal: Goal, _ input: EngineInput, _ out: EngineOutput) -> ChargePhase {
        let reading = input.sample?.reading
        let flowing = (proof?.isFlowing ?? false)
            || (proof?.isHeld != true && (reading?.currentMA ?? 0) > CutoffProof.noiseMA)
        if goal != .unplugged, proof != nil, flowing {
            if input.macOSWantsFull, (proof?.attempts ?? 0) > 0 { return .calibrating }
            let settling = !wasHeld && (proof?.attempts ?? 0) < Self.attemptsBeforeFailure && !stopIsBroken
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
            if case .charge = goal, lastGoal == .hold || lastGoal == .drain, !limitPending { out.events.append(.resumed) }
        }
        lastGoal = goal
        // A hold far below the limit is not the limit: the charge waits for the percentage of macOS.
        let isAtLimit = reading.level >= Double(out.limit) - Self.widestMargin - 0.5
        let held = goal == .hold && isAtLimit && filling != true && proof?.isHeld == true && !restingAtFull
        if held, limitPending { out.events.append(.limitReached) }
        limitPending = held ? false : filling == true ? true : limitPending
    }
    private func isGreen(_ goal: Goal) -> Bool { goal == .hold && proof?.isHeld == true && sleepingSince == nil }

    // MARK: Commands

    private mutating func watchForeignChanges(_ input: EngineInput) {
        foreignChanges.removeAll { input.uptime - $0 > 600 }
        guard let target else { return }
        let changed = (input.observed.chargingAllowed.map { $0 != target.charging } ?? false)
            || (input.observed.adapterConnected.map { $0 != target.adapter } ?? false)
        if changed, targetWasSeen, input.event != .didWake, sleepingSince == nil { foreignChanges.append(input.uptime) }
        targetWasSeen = !changed && input.observed.chargingAllowed != nil
    }

    private mutating func commands(
        _ input: EngineInput, to next: Target, resend: Bool, led wantedLED: ChargeCommand
    ) -> [ChargeCommand] {
        let observed = input.observed
        var list: [ChargeCommand] = []
        if next != target { targetWasSeen = false }
        let adapterUnknown = observed.adapterConnected == nil && input.canCutAdapter
        let unknown = isDue(unknown: adapterUnknown || observed.chargingAllowed == nil, input.uptime)
        // The adapter goes back in before charging changes, so a refused write never leaves the Mac without power.
        if next.adapter != (observed.adapterConnected ?? target?.adapter) || (resend && !next.adapter) || (unknown && adapterUnknown) {
            list.append(next.adapter ? .connectAdapter : .cutAdapter)
        }
        if next.charging != (observed.chargingAllowed ?? target?.charging) || (resend && !next.charging)
            || (unknown && observed.chargingAllowed == nil) {
            list.append(next.charging ? .allowCharging : .stopCharging)
        }
        if led != wantedLED {
            list.append(wantedLED)
            led = wantedLED
        }
        return list
    }

    /// True when a key that holds a value nobody knows should be written again: at once, then with growing gaps.
    private mutating func isDue(unknown: Bool, _ uptime: TimeInterval) -> Bool {
        guard unknown else {
            unknownRetry = nil
            return false
        }
        if let unknownRetry, uptime < unknownRetry.at { return false }
        let gap = min((unknownRetry?.gap ?? 1) * 2, Self.longestResend)
        unknownRetry = (uptime + gap, gap)
        return true
    }

    /// Gives control back to macOS, again and again until the keys show it, then stays out of the way.
    package mutating func letGo(_ observed: ControlState, canCutAdapter: Bool) -> [ChargeCommand] {
        let hadLED = led != nil
        if target != nil { owesNormal = true }
        target = nil
        led = nil
        proof = nil
        drainEnd = nil
        filling = nil
        allowedSince = nil
        stopSentAt = nil
        foreignChanges = []
        if observed.chargingAllowed == true, !canCutAdapter || observed.adapterConnected == true { owesNormal = false }
        guard owesNormal else { return hadLED ? [.ledSystem] : [] }
        return (canCutAdapter ? [.connectAdapter] : []) + [.allowCharging, .ledSystem]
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
