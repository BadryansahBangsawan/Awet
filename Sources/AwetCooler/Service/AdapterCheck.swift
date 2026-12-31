import AwetCore
import Foundation

/// Notices that the cooler's adapter cannot feed the level it was given, and tries again later.
struct AdapterCheck {
    static let share = 0.6
    static let patience: TimeInterval = 10
    static let rest: TimeInterval = 600

    private var weak: (level: Int, since: TimeInterval)?
    private var limit: (level: Int, until: TimeInterval)?

    /// The highest level worth asking for, nil without a limit.
    mutating func cap(at now: TimeInterval) -> Int? {
        if let limit, now >= limit.until { self.limit = nil }
        return limit?.level
    }

    /// What the guard reported, only while connected and without a hold of its own.
    mutating func look(_ output: CoolerOutput, watts: Int, at now: TimeInterval) {
        guard case .level(let level) = output, Double(watts) < Double(output.expectedWatts) * Self.share else { return forget() }
        guard let weak, weak.level == level else { return self.weak = (level, now) }
        guard now - weak.since >= Self.patience else { return }
        limit = (level - 1, now + Self.rest)
        self.weak = nil
    }

    /// The watts say nothing at the moment.
    mutating func forget() { weak = nil }
}
