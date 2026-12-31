import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// Weeks of random life with a helper that is refused, blinded and killed. The seed in a failure repeats that run:
/// `AWET_SIM_SEEDS=7,8 scripts/test.sh LongRunTests`.
@Suite struct LongRunTests {
    private static let seeds: [UInt64] = ProcessInfo.processInfo.environment["AWET_SIM_SEEDS"]
        .map { $0.split(separator: ",").compactMap { UInt64($0) } } ?? [1, 2, 3, 4]

    @Test(arguments: seeds)
    func weeksOfRandomUseKeepTheLimit(seed: UInt64) {
        let life = RandomLife(seed: seed)
        life.live(days: 21)
        #expect(life.fault == nil, "seed \(seed): \(life.fault ?? "") after \(life.diary.suffix(12).joined(separator: " | "))")
        // A run in which little happened proves little.
        #expect(life.stops > 50 && life.drains > 0 && life.sleeps > 30, "stops \(life.stops) drains \(life.drains) sleeps \(life.sleeps)")
    }
}

/// SplitMix64: the same numbers for the same seed on every Mac.
private struct SeededNumbers: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private final class RandomLife {
    private let bench: HelperBench
    private var numbers: SeededNumbers
    private(set) var diary: [String] = []
    private(set) var fault: String?
    private(set) var stops = 0, drains = 0, sleeps = 0

    private var isAsleep = false
    private var wasStopped = false, wasCut = false
    /// The level may not rise more than a point above this. It follows the battery down to the limit, never up.
    private var ceiling = 100.0
    /// Awet is not in control, or was asked to charge to full.
    private var isExcused = false
    /// A stop that starts now needs its delay, whatever the engine does.
    private var excusedUntil = 0.0
    private var lastLimit = 0
    private var lastMode = PowerMode.normal
    private var changedAt = 0.0
    private var lagEndsAt: TimeInterval?

    private var mac: SimulatedMac { bench.mac }

    init(seed: UInt64) {
        numbers = SeededNumbers(state: seed)
        bench = HelperBench(level: 50)
        mac.stopDelay = Double.random(in: 1...38, using: &numbers)
    }

    func live(days: Double) {
        let end = mac.uptime + days * 86_400
        while mac.uptime < end, fault == nil {
            act()
            pass(Double.random(in: 60...5400, using: &numbers))
        }
        bench.conflicts = []
        if fault == nil, !(bench.core.shutDown() && mac.isNormal) { fail("not normal after the end") }
    }

    private func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &numbers) < share }
    private func number(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &numbers) }

    // MARK: What happens

    private func act() {
        // Nobody works on a flat battery for long.
        if mac.level < 12, !mac.pluggedIn { return plug(true) }
        switch number(0...21) {
        case 0...4: plug(!mac.pluggedIn)
        case 5...8: sleep(hours: Double.random(in: 0.1...10, using: &numbers))
        case 9: restart()
        case 10, 11: changeSettings()
        case 12: changeMode()
        case 13: changeRules()
        case 14:
            mac.temperatureC = Double(number(28...44))
            note("\(mac.temperatureC) C")
        case 15:
            mac.chargeWatts = Double(number(5...60))
            mac.systemWatts = Double(number(4...25))
            note("\(mac.chargeWatts) W in")
        case 16: shortFault()
        case 17: longBlindness()
        case 18: otherLimiter()
        case 19:
            mac.shownPercent = min(100, Int(mac.level.rounded(.up)) + number(0...4))
            lagEndsAt = mac.uptime + Double(number(600...10_000))
            note("shown stays \(mac.shownPercent ?? 0)")
        case 20:
            mac.keys["CHTE"]?.bytes = [7, 0, 0, 0]
            forgive()
            note("unknown value")
        default: mac.lidClosed.toggle()
        }
    }

    private func plug(_ on: Bool) {
        mac.pluggedIn = on
        note(on ? "plug" : "unplug")
    }

    private func restart() {
        note("restart")
        forgive()
        if chance(0.3) { mac.refuse = refusals() }
        bench.restart()
        if mac.refuse.isEmpty, !mac.isNormal { fail("not normal after a restart") }
    }

    private func changeSettings() {
        var settings = ChargeSettings()
        settings.limit = number(50...100)
        settings.resume = number(30...98)
        settings.maxBatteryWatts = chance(0.4) ? Double(number(5...45)) : nil
        settings.enabled = chance(0.95)
        bench.core.run(.apply(settings))
        note("limit \(settings.limit)/\(settings.resume) cap \(settings.maxBatteryWatts ?? 0) on \(settings.enabled)")
    }

    private func changeMode() {
        let mode = PowerMode.allCases[number(0...3)]
        bench.core.run(.setMode(mode))
        note("mode \(mode)")
        pass(Double(number(60...7200)))
        // Closed valves are opened again, or the battery would do nothing for the rest of the run.
        forgive()
        if mode != .chargeToFull { bench.core.run(.setMode(.normal)) }
        note("mode normal")
    }

    private func changeRules() {
        let rules = (0..<number(0...3)).map { _ in
            let limit = number(50...100)
            return ChargeRule(
                place: .home, days: Set((1...7).filter { _ in chance(0.5) } + [1]), startMinute: number(0...1439),
                endMinute: number(0...1439), limit: limit, resume: number(20...(limit - 2)))
        }
        bench.core.run(.saveRules(rules))
        note("\(rules.count) rules")
    }

    private func refusals() -> Set<ChargeWrite> {
        Set([ChargeWrite.stopCHTE, .allowCHTE, .cutCHIE, .joinCHIE].filter { _ in chance(0.5) })
    }

    /// A few seconds of refused writes or failed reads.
    private func shortFault() {
        if chance(0.5) {
            note("refused")
            mac.refuse = refusals()
            mac.refusesWrites = chance(0.5)
        } else {
            note("blind")
            mac.unreadable = true
        }
        let seconds = Double(number(1...6))
        if chance(0.5) { sleep(hours: Double.random(in: 0.5...8, using: &numbers), faultFor: seconds) } else { pass(seconds) }
        endFault()
    }

    private func endFault() {
        mac.refusesWrites = false
        mac.unreadable = false
    }

    private func longBlindness() {
        note("long blind")
        mac.unreadable = true
        isExcused = true
        pass(30)
        if !mac.isNormal { fail("not normal while the battery is unreadable") }
        pass(Double(number(60...3600)))
        mac.unreadable = false
        bench.core.tick()
        isExcused = false
        forgive()
    }

    private func forgive() { excusedUntil = mac.uptime + mac.stopDelay + 15 }

    private func otherLimiter() {
        note("BatFi")
        bench.conflicts = ["BatFi"]
        isExcused = true
        pass(60)
        if !mac.isNormal { fail("not normal beside another limiter") }
        pass(Double(number(60...7200)))
        bench.conflicts = []
        pass(40)
        isExcused = false
        forgive()
    }

    // MARK: Time

    /// `faultFor` ends a running fault that many seconds after the Mac began to fall asleep.
    private func sleep(hours: Double, faultFor: TimeInterval? = nil) {
        sleeps += 1
        note("sleep \(String(format: "%.1f", hours)) h")
        let faultEnd = faultFor.map { mac.uptime + $0 }
        let lid = mac.lidClosed, watts = mac.systemWatts
        mac.lidClosed = chance(0.7)
        bench.core.prepareForSleep { seconds in
            mac.advance(seconds)
            if let faultEnd, mac.uptime >= faultEnd { endFault() }
        }
        endFault()
        isAsleep = true
        mac.systemWatts = 0.4
        check()
        let end = mac.uptime + hours * 3600
        while mac.uptime < end, fault == nil {
            // Only looked at: a Mac that wakes earlier for another reason still carries out the wake that was booked.
            let booked = bench.bookedWake.map { max(1, $0.timeIntervalSince1970 + 2 - mac.uptime) } ?? .infinity
            mac.advance(min(Double(number(300...7200)), end - mac.uptime, booked))
            check()
            guard mac.uptime < end else { break }
            // Plugging in wakes the Mac for a moment; so does macOS itself. Both end without a warning.
            if chance(0.2) { plug(!mac.pluggedIn) }
            mac.isFullyAwake = false
            if chance(0.2) { mac.unreadable = true }
            let wakeEnd = mac.uptime + Double(number(3...45))
            while mac.uptime < wakeEnd {
                mac.advance(min(bench.core.tick(), 2))
                if chance(0.3) { mac.unreadable = false }
                check()
            }
            mac.unreadable = false
            bench.core.tick()
            mac.advance(1)
        }
        isAsleep = false
        mac.isFullyAwake = true
        mac.lidClosed = lid
        mac.systemWatts = watts
        note("wake")
        bench.core.tick(.didWake)
        check()
    }

    private func pass(_ seconds: TimeInterval) {
        let end = mac.uptime + seconds
        while mac.uptime < end, fault == nil {
            let pause = bench.core.tick()
            check()
            mac.advance(max(0.1, min(pause, end - mac.uptime)))
            if let lag = lagEndsAt, mac.uptime > lag {
                mac.shownPercent = nil
                lagEndsAt = nil
            }
            check()
        }
    }

    // MARK: What must be true

    private func check() {
        if mac.stopKeySet, !wasStopped { stops += 1 }
        if mac.adapterKeySet, !wasCut { drains += 1 }
        wasStopped = mac.stopKeySet
        wasCut = mac.adapterKeySet
        guard let status = bench.core.snapshot().status, let settings = bench.core.snapshot().settings else { return }
        let level = mac.level, limit = Double(status.effectiveLimit)
        if status.effectiveLimit != lastLimit { forgive() }
        lastLimit = status.effectiveLimit
        // At the floor battery-only ends by itself.
        if status.mode != lastMode { changedAt = mac.uptime }
        lastMode = status.mode
        if isExcused || mac.uptime < excusedUntil || status.mode == .chargeToFull || !settings.enabled {
            ceiling = level
        } else {
            ceiling = max(limit, min(ceiling, level))
        }
        if level > ceiling + 1 { fail("level \(level) with limit \(limit), ceiling \(ceiling), \(status.phase)") }
        guard mac.adapterKeySet else { return }
        if isAsleep { fail("adapter cut while asleep") }
        // Right after a change the keys may still show the old wish.
        guard mac.pluggedIn, mac.uptime - changedAt > 15 else { return }
        let lowest = status.mode == .batteryOnly
            ? Double(settings.safeFloor) : max(Double(status.effectiveResume), limit - 5)
        if level < lowest - 0.3 { fail("drained to \(level), limit \(limit), mode \(status.mode)") }
    }

    private func note(_ text: String) {
        changedAt = mac.uptime
        diary.append("\(text) @\(String(format: "%.1f", mac.level))")
    }

    private func fail(_ text: String) { fault = fault ?? "\(text) at \(Int(mac.uptime)) s" }
}
