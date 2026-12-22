import Foundation
import Testing
@testable import AwetCore

struct ChargeRuleScheduleTests {
    /// Two rules with the same hours: the one made last wins, whatever their ids are.
    @Test func theNewestOfTwoEqualRulesWins() {
        let ids = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        for order in [ids, ids.reversed()] {
            let rules = order.map { ChargeRule(id: $0, place: .pin, days: Set(1...7), startMinute: 0, endMinute: 0, limit: 80, resume: 70) }
            #expect(rules.active(at: Date(timeIntervalSince1970: 1_797_900_000))?.id == order[1])
        }
    }
}
