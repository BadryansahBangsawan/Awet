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
    /// The rule in force: the shortest one wins, then the one that starts later, then the
    /// one made last. The helper and every screen ask here,
    /// so a limit changed on screen always belongs to the rule that is really running.
    public func active(at date: Date, calendar: Calendar = .current) -> ChargeRule? {
        enumerated().filter { $0.element.applies(at: date, calendar: calendar) }
            .min { ($0.element.length, -$0.element.startMinute, -$0.offset) < ($1.element.length, -$1.element.startMinute, -$1.offset) }?
            .element
    }
}

extension BatteryService {
    /// Changes the limit the user sees. A rule in force wins over the general setting, so then the change belongs to
    /// the rule. Every screen, the island and the mascot change the limit through here.
    public func changeLimit(to limit: Int? = nil, resume: Int? = nil) async {
        // Moving the limit by hand ends "100% once".
        if status?.mode == .chargeToFull, limit != nil { await setMode(.normal) }
        if let date = status?.reading.date, var rule = rules.active(at: date) {
            rule.limit = limit ?? rule.limit
            rule.resume = min(resume ?? rule.resume, rule.limit - 2)
            await save(rule: rule)
        } else {
            var changed = settings
            changed.limit = limit ?? changed.limit
            changed.resume = min(resume ?? changed.resume, changed.limit - 2)
            await apply(changed)
        }
    }
}
