import AwetCore
import Foundation

/// From temperatures to what the cooler should do. Pure: seconds that only ever rise are passed in as `now`.
struct Ladder {
    struct Situation {
        var mode: CoolerMode
        var rules = CoolerRules()
        var batteryC: Double?
        var hasCharger = true
        /// Minutes since midnight.
        var minute = 12 * 60
        /// The guard says the cooler really runs at a level.
        var isCooling = false
        /// The most the adapter can feed. nil without such a limit.
        var adapterCap: Int?
    }

    struct Decision: Equatable {
        var output: CoolerOutput
        /// Weightiest first. Only what really holds the cooler back.
        var holds: [CoolerHold] = []
    }

    static let patience: TimeInterval = 10
    static let dryingTime: TimeInterval = 120
    static let quietLevel = 2

    private var samples: [(at: TimeInterval, chipC: Double)] = []
    private var chip = Climb()
    private var battery = Climb()
    private var askedSince: TimeInterval?
    private var lastDecision: TimeInterval?
    private var lastCooled: TimeInterval?

    /// A reading of the hottest chip. An unreadable one is simply not told.
    mutating func read(_ chipC: Double, at now: TimeInterval) {
        guard chipC.isFinite else { return }
        samples = samples.filter { now - $0.at < Self.patience }.suffix(2) + [(now, chipC)]
    }

    mutating func decide(_ now: TimeInterval, _ situation: Situation) -> Decision {
        // Nobody asked for a while, as after sleep: what was hot then says nothing about now.
        if let last = lastDecision, now - last >= Self.patience {
            (chip, battery, askedSince) = (Climb(), Climb(), nil)
        }
        lastDecision = now
        askedSince = askedSince ?? now
        if situation.isCooling { lastCooled = now }

        if situation.mode == .off { return dry(now, else: .off) }
        if !situation.hasCharger, !situation.rules.runsOnBattery { return Decision(output: .off, holds: [.onBattery]) }

        var holds: [CoolerHold] = []
        var level = 5
        if situation.mode != .maximum {
            level = automatic(now, situation)
            if isUnreadable(now) {
                level = 0
                holds.append(.chipUnreadable)
            }
        }
        let isNight = situation.mode == .automatic && situation.rules.isQuiet(at: situation.minute) && level > Self.quietLevel
        if isNight || situation.mode == .silent { level = min(level, Self.quietLevel) }
        if let cap = situation.adapterCap, level > cap {
            level = cap
            holds.append(.weakAdapter)
        }
        if isNight { holds.append(.night) }
        if level > 0 { return Decision(output: .level(level), holds: holds) }
        let drying = dry(now, else: .fanOnly)
        return Decision(output: drying.output, holds: holds + drying.holds)
    }

    private mutating func automatic(_ now: TimeInterval, _ situation: Situation) -> Int {
        let rules = situation.rules
        samples.removeAll { now - $0.at >= Self.patience }
        // Two readings cannot tell which of them is the odd one.
        if samples.count == 3 { chip.move(to: samples.map(\.chipC).sorted()[1], steps: rules.steps, now) }
        guard rules.followsBattery, let batteryC = situation.batteryC else {
            battery = Climb()
            return chip.level
        }
        battery.move(to: batteryC, steps: [rules.batteryFromC, rules.batteryFromC + 3], now)
        return max(chip.level, battery.level)
    }

    private func isUnreadable(_ now: TimeInterval) -> Bool {
        samples.isEmpty && now - (askedSince ?? now) >= Self.patience
    }

    private func dry(_ now: TimeInterval, else rest: CoolerOutput) -> Decision {
        guard let lastCooled, now - lastCooled < Self.dryingTime else { return Decision(output: rest) }
        return Decision(output: .fanOnly, holds: [.drying])
    }
}

/// Steps that are climbed at once and left only after a while clearly below them.
private struct Climb {
    static let margin = 3.0
    static let slowness: TimeInterval = 30

    /// Per climbed step, since when it has been clearly below it.
    private var climbed: [TimeInterval?] = []
    var level: Int { climbed.count }

    mutating func move(to temperature: Double, steps: [Double], _ now: TimeInterval) {
        let reached = steps.filter { temperature >= $0 }.count
        while climbed.count < reached { climbed.append(nil) }
        for i in climbed.indices {
            climbed[i] = temperature < steps[i] - Self.margin ? climbed[i] ?? now : nil
        }
        while let since = climbed.last ?? nil, now - since >= Self.slowness { climbed.removeLast() }
    }
}

extension CoolerRules {
    /// Five rising steps between 40 and 95 degrees.
    var isValid: Bool {
        steps.count == 5 && steps.allSatisfy { (40...95).contains($0) } && zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 }
            && batteryFromC.isFinite
    }

    func isQuiet(at minute: Int) -> Bool {
        guard quietAtNight else { return false }
        return quietFromMinute <= quietToMinute
            ? (quietFromMinute..<quietToMinute).contains(minute) : minute >= quietFromMinute || minute < quietToMinute
    }
}
