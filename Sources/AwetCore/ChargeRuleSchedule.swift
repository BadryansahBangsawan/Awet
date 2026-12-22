import Foundation

extension ChargeRule {
    /// Days count from Monday = 1. Equal start and end means the whole day.
    public func applies(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        // Calendar counts from Sunday = 1.
        let today = ((parts.weekday ?? 1) + 5) % 7 + 1
        let yesterday = (today + 5) % 7 + 1
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if startMinute < endMinute { return days.contains(today) && (startMinute..<endMinute).contains(minute) }
        return (days.contains(today) && minute >= startMinute) || (days.contains(yesterday) && minute < endMinute)
    }

    fileprivate var length: Int {
        let minutes = endMinute - startMinute
        return minutes > 0 ? minutes : minutes + 24 * 60
    }
}

extension [ChargeRule] {
    /// The rule in force: the shortest one wins, then the one that starts later. The helper and every screen ask here,
    /// so a limit changed on screen always belongs to the rule that is really running.
    public func active(at date: Date, calendar: Calendar = .current) -> ChargeRule? {
        filter { $0.applies(at: date, calendar: calendar) }
            .min { ($0.length, -$0.startMinute, $0.id.uuidString) < ($1.length, -$1.startMinute, $1.id.uuidString) }
    }
}
