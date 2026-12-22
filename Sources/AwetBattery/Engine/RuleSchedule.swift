import AwetCore
import Foundation

package enum RuleSchedule {
    package static func active(_ rules: [ChargeRule], at date: Date, calendar: Calendar) -> ChargeRule? {
        rules.active(at: date, calendar: calendar)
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
}
