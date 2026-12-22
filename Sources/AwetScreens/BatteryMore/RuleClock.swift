import AwetCore
import Foundation

/// The time arithmetic of charge rules. A rule added later wins where two overlap; a rule that ends before it
/// starts runs into the next day and belongs to the day it started on.
enum RuleClock {
    static let day = 1440
    static let week = 7 * day
    static let timeStep = 15
    static let limitStep = 5

    /// One stretch of a day under the same rule. `ruleID` nil is the general limit.
    struct Segment: Equatable, Identifiable {
        var start: Int
        var end: Int
        var ruleID: UUID?
        var place: PlaceKind?
        var limit: Int
        var id: Int { start }
    }

    struct Overlap: Equatable {
        var rule: ChargeRule
        /// The other rule is used where the two meet.
        var otherWins: Bool
    }

    /// 1 = Monday ... 7 = Sunday.
    static func weekday(_ date: Date, calendar: Calendar = .current) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    static func minute(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static func applies(_ rule: ChargeRule, day weekday: Int, minute: Int) -> Bool {
        guard rule.enabled else { return false }
        if rule.startMinute <= rule.endMinute {
            return rule.days.contains(weekday) && minute >= rule.startMinute && minute < rule.endMinute
        }
        let yesterday = weekday == 1 ? 7 : weekday - 1
        return (rule.days.contains(weekday) && minute >= rule.startMinute) || (rule.days.contains(yesterday) && minute < rule.endMinute)
    }

    static func active(_ rules: [ChargeRule], at date: Date) -> ChargeRule? {
        rules.last { applies($0, day: weekday(date), minute: minute(date)) }
    }

    static func segments(_ rules: [ChargeRule], day weekday: Int, fallback: Int) -> [Segment] {
        var cuts: Set<Int> = [0, day]
        for rule in rules where rule.enabled {
            cuts.insert(min(day, max(0, rule.startMinute)))
            cuts.insert(min(day, max(0, rule.endMinute)))
        }
        let sorted = cuts.sorted()
        var list: [Segment] = []
        for (start, end) in zip(sorted, sorted.dropFirst()) {
            let rule = rules.last { applies($0, day: weekday, minute: start) }
            if let last = list.last, last.ruleID == rule?.id {
                list[list.count - 1].end = end
            } else {
                list.append(Segment(start: start, end: end, ruleID: rule?.id, place: rule?.place, limit: rule?.limit ?? fallback))
            }
        }
        return list
    }

    static func snapTime(_ minute: Int) -> Int {
        Int((Double(minute) / Double(timeStep)).rounded()) * timeStep
    }

    static func snapLimit(_ value: Double) -> Int {
        let snapped = Int((value / Double(limitStep)).rounded()) * limitStep
        return min(ChargeSettings.limitRange.upperBound, max(ChargeSettings.limitRange.lowerBound, snapped))
    }

    /// A rule with a new limit keeps its resume gap, at least two points below.
    static func limited(_ rule: ChargeRule, to limit: Int) -> ChargeRule {
        var rule = rule
        let gap = max(2, rule.limit - rule.resume)
        rule.limit = limit
        rule.resume = max(20, limit - gap)
        return rule
    }

    /// Moves the boundary between two neighbouring segments. Returns only the rules that changed.
    static func moveEdge(
        _ rules: [ChargeRule], between left: Segment, and right: Segment, to minute: Int
    ) -> [ChargeRule] {
        let old = right.start
        let new = min(right.end - timeStep, max(left.start + timeStep, snapTime(minute)))
        guard new != old, new > 0, new < day else { return [] }
        var changed: [ChargeRule] = []
        if var rule = rules.first(where: { $0.id == left.ruleID }), rule.endMinute % day == old {
            rule.endMinute = new
            changed.append(rule)
        }
        if var rule = rules.first(where: { $0.id == right.ruleID }), rule.startMinute == old {
            rule.startMinute = new
            changed.append(rule)
        }
        return changed
    }

    /// Minutes of the week a rule covers, as ranges that do not wrap.
    static func ranges(_ rule: ChargeRule) -> [Range<Int>] {
        let length = rule.endMinute >= rule.startMinute ? rule.endMinute - rule.startMinute : day - rule.startMinute + rule.endMinute
        guard length > 0 else { return [] }
        return rule.days.flatMap { weekday -> [Range<Int>] in
            let start = (weekday - 1) * day + rule.startMinute
            let end = start + length
            return end <= week ? [start..<end] : [start..<week, 0..<(end - week)]
        }
    }

    /// Enabled rules that share time with `candidate`, and which one is used there.
    static func overlaps(_ candidate: ChargeRule, in rules: [ChargeRule]) -> [Overlap] {
        let mine = ranges(candidate)
        let position = rules.firstIndex { $0.id == candidate.id } ?? rules.count
        return rules.enumerated().compactMap { index, rule in
            guard rule.id != candidate.id, rule.enabled, ranges(rule).contains(where: { other in mine.contains { $0.overlaps(other) } })
            else { return nil }
            return Overlap(rule: rule, otherWins: index > position)
        }
    }
}
