import AwetCore
import Foundation

package enum RuleSchedule {
    /// The rule in force: the shortest one wins, then the one that starts later.
    package static func active(_ rules: [ChargeRule], at date: Date, calendar: Calendar) -> ChargeRule? {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        // Calendar counts from Sunday = 1; rules count from Monday = 1.
        let today = ((parts.weekday ?? 1) + 5) % 7 + 1
        let yesterday = (today + 5) % 7 + 1
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return rules.filter { rule in
            guard rule.enabled else { return false }
            if rule.startMinute < rule.endMinute {
                return rule.days.contains(today) && (rule.startMinute..<rule.endMinute).contains(minute)
            }
            return (rule.days.contains(today) && minute >= rule.startMinute)
                || (rule.days.contains(yesterday) && minute < rule.endMinute)
        }
        .min { (length($0), -$0.startMinute, $0.id.uuidString) < (length($1), -$1.startMinute, $1.id.uuidString) }
    }

    /// Settings with the active rule's limit and resume level put in.
    package static func effective(_ settings: ChargeSettings, rule: ChargeRule?) -> ChargeSettings {
        var result = settings
        if let rule {
            result.limit = rule.limit
            result.resume = rule.resume
        }
        return result.normalized
    }

    /// Equal start and end means the whole day.
    private static func length(_ rule: ChargeRule) -> Int {
        let minutes = rule.endMinute - rule.startMinute
        return minutes > 0 ? minutes : minutes + 24 * 60
    }
}
