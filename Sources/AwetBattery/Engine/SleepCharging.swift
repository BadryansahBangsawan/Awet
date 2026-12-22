import AwetCore
import Foundation

/// What this Mac has shown about wakes it was asked for. Kept between runs, and started again after a macOS update.
package struct WakeRecord: Codable, Sendable, Equatable {
    package static let needed = 3
    package var system: String
    package var onTime = 0
    package var failed = false
    package init(system: String) { self.system = system }

    package var isTrusted: Bool { !failed && onTime >= Self.needed }
}

/// Charging during sleep in short steps, each ended by a scheduled wake. While the Mac sleeps nobody can stop the
/// charge, so a step is allowed only when its wake is booked before the limit could be reached at the most power the
/// adapter can give, and only after this Mac proved that such wakes come on time with the lid closed.
package struct SleepCharging: Sendable {
    package struct Situation {
        package var now: Date
        package var isAsleep: Bool
        package var lidClosed: Bool
        package var pluggedIn: Bool
        package var wantsCharge: Bool
        /// nil when it is not known how much power could flow.
        package var secondsToLimit: TimeInterval?
        /// The Mac was last woken by its clock.
        package var wokenByTimer: Bool
        package var system: String
    }
    private struct Plan { var due: Date; var charges: Bool }

    private static let tolerance: TimeInterval = 30
    /// Shorter gaps between two looks mean the helper was running, so they prove nothing about a wake.
    private static let shortestNap: TimeInterval = 15
    private static let share = 0.8
    /// A fifth of the shortest step is more than the tolerance, so even a wake that is just not "late" is in time.
    private static let shortestStep: TimeInterval = 180
    /// Temperature is not watched during a step.
    private static let longestStep: TimeInterval = 1800
    private static let rehearsal: TimeInterval = 600

    package private(set) var record: WakeRecord?
    private var plan: Plan?
    private var lastLook: Date?

    package init(record: WakeRecord?) { self.record = record }

    /// True when charging may go on although nobody will be watching.
    package mutating func mayCharge(
        _ s: Situation, requested: Bool, schedule: (Date) -> Bool, cancel: () -> Void
    ) -> Bool {
        defer { lastLook = s.now }
        guard requested else {
            drop(cancel)
            record = nil
            return false
        }
        if record?.system != s.system { record = WakeRecord(system: s.system) }
        judge(s)
        guard s.isAsleep, s.pluggedIn, record?.failed == false else {
            drop(cancel)
            return false
        }
        if let plan {
            // A stronger adapter or a new limit shortens the time that is left, so the booked wake may be too late.
            if !plan.charges { return false }
            if s.wantsCharge, let left = s.secondsToLimit, left >= plan.due.timeIntervalSince(s.now) { return true }
            drop(cancel)
        }
        guard record?.isTrusted == true else {
            if s.lidClosed { book(s.now.addingTimeInterval(Self.rehearsal), charges: false, schedule) }
            return false
        }
        guard s.wantsCharge, let safe = s.secondsToLimit.map({ $0 * Self.share }), safe >= Self.shortestStep else { return false }
        return book(s.now.addingTimeInterval(min(safe, Self.longestStep)), charges: true, schedule)
    }

    /// Compares the wake that was asked for with the one that came.
    private mutating func judge(_ s: Situation) {
        guard let due = plan?.due, let last = lastLook, s.now >= due.addingTimeInterval(-1) else { return }
        let slept = last < due && s.now.timeIntervalSince(last) > Self.shortestNap
        plan = nil
        guard slept else { return }
        if s.now.timeIntervalSince(due) > Self.tolerance {
            record?.failed = true
        } else if s.lidClosed, s.wokenByTimer {
            record?.onTime += 1
        }
    }

    @discardableResult
    private mutating func book(_ due: Date, charges: Bool, _ schedule: (Date) -> Bool) -> Bool {
        guard schedule(due) else { return false }
        plan = Plan(due: due, charges: charges)
        return true
    }

    private mutating func drop(_ cancel: () -> Void) {
        guard plan != nil else { return }
        plan = nil
        cancel()
    }
}

extension SleepCharging {
    /// Time to a level at the most power that can enter: what the adapter is rated for, or the most this battery ever
    /// took if that was more. The present power is no guide, because it rises when the Mac falls asleep.
    static func secondsToLimit(_ reading: BatteryReading, level: Double, highestWatts: Double) -> TimeInterval? {
        guard let rated = reading.adapterRatedWatts, rated > 0 else { return nil }
        return reading.missingWattHours(to: level) / max(Double(rated), highestWatts) * 3600
    }
}
