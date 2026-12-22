import Foundation

/// Keeps the average power into the battery at a cap by resting between charge pulses. The bucket fills at the
/// cap and drains with what the battery really takes. During a pulse the hardware decides the power.
struct WattBudget {
    static let minimumOn: TimeInterval = 60
    static let minimumOff: TimeInterval = 60
    /// Unused budget kept for later, in seconds of the cap. Keeps a slow charge from earning a long burst.
    private static let keep: TimeInterval = 180

    private(set) var isResting = false
    private var joules = 0.0
    private var peakWatts = 0.0
    private var changedAt: TimeInterval?
    private var average = WattAverage()

    var averageWatts: Double? { average.value }

    /// `watts` is the power into the battery now; `charging` is false while the battery rests for another reason.
    mutating func advance(to uptime: TimeInterval, after dt: TimeInterval, watts: Double, cap: Double, charging: Bool) {
        let inflow = max(0, watts)
        average.add(inflow, for: dt, at: uptime)
        joules += (cap - inflow) * dt
        if inflow > cap { peakWatts = max(inflow, peakWatts * 0.99) }
        let pulse = max(0, peakWatts - cap) * Self.minimumOn
        joules = min(joules, max(pulse, cap * Self.keep))
        let since = changedAt.map { uptime - $0 } ?? .infinity
        if isResting {
            if joules >= pulse, since >= Self.minimumOff { change(to: false, at: uptime) }
        } else if joules <= 0, charging, inflow > cap, since >= Self.minimumOn {
            change(to: true, at: uptime)
        }
    }

    private mutating func change(to resting: Bool, at uptime: TimeInterval) {
        isResting = resting
        changedAt = uptime
    }
}

/// Mean over the last quarter of an hour, kept as one total per minute.
struct WattAverage {
    private static let window: TimeInterval = 900
    private var minutes: [(start: TimeInterval, joules: Double, seconds: TimeInterval)] = []

    var value: Double? {
        let seconds = minutes.reduce(0) { $0 + $1.seconds }
        return seconds > 0 ? minutes.reduce(0) { $0 + $1.joules } / seconds : nil
    }

    mutating func add(_ watts: Double, for dt: TimeInterval, at uptime: TimeInterval) {
        guard dt > 0 else { return }
        if let last = minutes.last, uptime - last.start < 60 {
            minutes[minutes.count - 1].joules += watts * dt
            minutes[minutes.count - 1].seconds += dt
        } else {
            minutes.append((uptime, watts * dt, dt))
        }
        minutes.removeAll { uptime - $0.start > Self.window }
    }
}
