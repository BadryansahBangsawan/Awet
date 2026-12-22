import AwetCore
import Foundation
import Testing
@testable import AwetBattery

@Suite struct RuleScheduleTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Makassar") ?? .gmt
        return calendar
    }()
    /// 21 December 2026 is a Monday.
    private func december(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }
    private func rule(_ days: Set<Int>, _ start: Int, _ end: Int, limit: Int = 60, on: Bool = true) -> ChargeRule {
        ChargeRule(place: .home, days: days, startMinute: start * 60, endMinute: end * 60, limit: limit, resume: 50, enabled: on)
    }

    @Test func startsAndEndsOnTheMinute() {
        let work = rule([1], 7, 14)
        #expect(RuleSchedule.active([work], at: december(21, 6, 59), calendar: calendar) == nil)
        #expect(RuleSchedule.active([work], at: december(21, 7), calendar: calendar) == work)
        #expect(RuleSchedule.active([work], at: december(21, 14), calendar: calendar) == nil)
        #expect(RuleSchedule.active([work], at: december(22, 8), calendar: calendar) == nil)
    }

    @Test func runsPastMidnightFromTheDayItStarted() {
        let night = rule([7], 22, 6)
        #expect(RuleSchedule.active([night], at: december(20, 23), calendar: calendar) == night)
        #expect(RuleSchedule.active([night], at: december(21, 5, 59), calendar: calendar) == night)
        #expect(RuleSchedule.active([night], at: december(21, 23), calendar: calendar) == nil)
        #expect(RuleSchedule.active([night], at: december(20, 3), calendar: calendar) == nil)
    }

    @Test func theNarrowerRuleWinsThenTheLaterStart() {
        let wide = rule([1], 0, 23), narrow = rule([1], 9, 12), later = rule([1], 10, 13)
        #expect(RuleSchedule.active([wide, narrow], at: december(21, 9), calendar: calendar) == narrow)
        #expect(RuleSchedule.active([wide, narrow, later], at: december(21, 11), calendar: calendar) == later)
    }

    @Test func aDisabledRuleDoesNothing() {
        #expect(RuleSchedule.active([rule([1], 0, 23, on: false)], at: december(21, 9), calendar: calendar) == nil)
    }
}

@Suite struct LowPowerPolicyTests {
    @Test func turnsOnBelowTheLevelAndOffAgain() {
        var policy = LowPowerPolicy()
        #expect(policy.step(level: 31, pluggedIn: false, below: 30, isOn: false) == nil)
        #expect(policy.step(level: 30, pluggedIn: false, below: 30, isOn: false) == .turnOn)
        #expect(policy.step(level: 32, pluggedIn: false, below: 30, isOn: true) == nil)
        #expect(policy.step(level: 32, pluggedIn: true, below: 30, isOn: true) == .turnOff)
    }

    @Test func respectsTheUser() {
        var policy = LowPowerPolicy()
        // Turned on by hand: never turned off by Awet.
        #expect(policy.step(level: 20, pluggedIn: false, below: 30, isOn: true) == nil)
        #expect(policy.step(level: 20, pluggedIn: true, below: 30, isOn: true) == nil)
        // Turned off by hand after Awet turned it on: stays off.
        #expect(policy.step(level: 20, pluggedIn: false, below: 30, isOn: false) == .turnOn)
        #expect(policy.step(level: 19, pluggedIn: false, below: 30, isOn: false) == nil)
    }

    @Test func switchingTheFeatureOffRestores() {
        var policy = LowPowerPolicy(owned: true)
        #expect(policy.step(level: 20, pluggedIn: false, below: nil, isOn: true) == .turnOff)
    }
}
