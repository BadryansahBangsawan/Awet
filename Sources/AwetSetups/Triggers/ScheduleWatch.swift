import AwetCore
import Foundation

/// When a schedule is due. Works with calendar days, so sleep, a restart or a new time zone never fires one day twice.
enum ScheduleWatch {
    static let grace: TimeInterval = 2 * 3600
    /// Later than this it was missed, not reached.
    static let onTime: TimeInterval = 120

    struct Due: Equatable {
        var date: Date
        var fired: SetupMemory.Fired
        var late: Bool
    }

    static func latest(days: Set<Int>, minute: Int, at now: Date, calendar: Calendar) -> (date: Date, day: String)? {
        for back in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: now)),
                let date = moment(minute, on: day, days: days, calendar: calendar), date <= now else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            return (date, String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        }
        return nil
    }

    static func due(days: Set<Int>, minute: Int, fired: SetupMemory.Fired?, at now: Date, calendar: Calendar) -> Due? {
        guard let (date, day) = latest(days: days, minute: minute, at: now, calendar: calendar), now.timeIntervalSince(date) <= grace else { return nil }
        if let fired, fired.minute == minute, day <= fired.day { return nil }
        return Due(date: date, fired: SetupMemory.Fired(day: day, minute: minute), late: now.timeIntervalSince(date) > onTime)
    }

    static func next(days: Set<Int>, minute: Int, after now: Date, calendar: Calendar) -> Date? {
        for ahead in 0...7 {
            if let day = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now)),
                let date = moment(minute, on: day, days: days, calendar: calendar), date > now { return date }
        }
        return nil
    }

    private static func moment(_ minute: Int, on day: Date, days: Set<Int>, calendar: Calendar) -> Date? {
        // Calendar counts from Sunday = 1.
        guard days.contains((calendar.component(.weekday, from: day) + 5) % 7 + 1) else { return nil }
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }
}
