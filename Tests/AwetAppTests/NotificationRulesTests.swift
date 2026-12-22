import AwetCore
import Foundation
import Testing
@testable import AwetApp

struct NotificationRulesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func facts(
        _ seconds: Double, _ phase: ChargePhase?, mode: PowerMode = .normal, percent: Int = 70,
        update: String? = nil, free: Int64? = nil, inFront: Bool = false
    ) -> NotificationFacts {
        NotificationFacts(
            now: start.addingTimeInterval(seconds), phase: phase, mode: mode, percent: percent,
            updateVersion: update, freeBytes: free, isInFront: inFront)
    }

    private func kinds(_ rules: inout NotificationRules, _ list: [NotificationFacts]) -> [NoticeKind] {
        list.flatMap { rules.evaluate($0).map(\.kind) }
    }

    @Test func cutoffFailureIsSaidOnceAndOnlyWhenItStays() {
        var rules = NotificationRules()
        #expect(kinds(&rules, [facts(0, .stillCharging), facts(30, .stillCharging)]) == [])
        #expect(kinds(&rules, [facts(61, .stillCharging), facts(200, .stillCharging)]) == [.cutoffFailed])
    }

    @Test func aShortStillChargingSaysNothing() {
        var rules = NotificationRules()
        let list = [facts(0, .stillCharging), facts(30, .holding(at: 80)), facts(70, .stillCharging), facts(100, .stillCharging)]
        #expect(kinds(&rules, list) == [])
    }

    @Test func nothingIsRepeatedAfterARelaunch() {
        var first = NotificationRules()
        #expect(kinds(&first, [facts(0, .stillCharging), facts(61, .stillCharging)]) == [.cutoffFailed])
        var second = NotificationRules(memory: first.memory)
        #expect(kinds(&second, [facts(100, .stillCharging), facts(200, .stillCharging)]) == [])
    }

    @Test func helperLostNeedsAHelperThatWorkedBefore() {
        var never = NotificationRules()
        #expect(kinds(&never, [facts(0, .helperMissing), facts(100, .helperMissing)]) == [])

        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .helperMissing), facts(20, .helperMissing), facts(40, .helperMissing), facts(90, .helperMissing)]
        #expect(kinds(&rules, list) == [.helperLost])
    }

    @Test func helperRemovedWhileTheUserLooksStaysQuiet() {
        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .helperMissing, inFront: true), facts(40, .helperMissing, inFront: true), facts(90, .helperMissing)]
        #expect(kinds(&rules, list) == [])
    }

    @Test func limitReachedNeedsTheChargeToBeSeen() {
        var atLaunch = NotificationRules()
        #expect(kinds(&atLaunch, [facts(0, .holding(at: 80), percent: 80)]) == [])

        var rules = NotificationRules()
        let list = [
            facts(0, .charging(to: 80), percent: 79), facts(5, .holding(at: 80), percent: 80),
            facts(10, .charging(to: 80), percent: 70), facts(15, .holding(at: 80), percent: 80),
            facts(20, .unplugged, percent: 60), facts(25, .charging(to: 80), percent: 60), facts(30, .holding(at: 80), percent: 80),
        ]
        #expect(kinds(&rules, list) == [.limitReached, .limitReached])
    }

    @Test func fullChargeDoneIsSaidOnce() {
        var rules = NotificationRules()
        let list = [
            facts(0, .charging(to: 100), mode: .chargeToFull, percent: 99),
            facts(5, .holding(at: 100), mode: .normal, percent: 100),
            facts(10, .holding(at: 100), mode: .normal, percent: 100),
        ]
        #expect(kinds(&rules, list) == [.chargedToFull])
    }

    @Test func heatPauseIsSaidOncePerEpisode() {
        var rules = NotificationRules()
        let hot = ChargePhase.heatPaused(temperatureC: 41)
        let list = [facts(0, hot), facts(30, .charging(to: 80)), facts(120, hot), facts(900, hot)]
        #expect(kinds(&rules, list) == [.heatPaused, .heatPaused])
    }

    @Test func conflictMattersOnlyAfterAwetWasInCharge() {
        var never = NotificationRules()
        #expect(kinds(&never, [facts(0, .conflict(["BatFi"])), facts(90, .conflict(["BatFi"]))]) == [])

        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .conflict(["BatFi"])), facts(70, .conflict(["BatFi"])), facts(200, .conflict(["BatFi"]))]
        #expect(kinds(&rules, list) == [.conflict])
    }

    @Test func anUpdateIsAnnouncedOncePerVersion() {
        var rules = NotificationRules()
        let list = [facts(0, nil, update: "1.1.0"), facts(5, nil, update: "1.1.0"), facts(9, nil, update: nil), facts(12, nil, update: "1.2.0")]
        #expect(kinds(&rules, list) == [.update, .update])
    }

    @Test func aNearlyFullDiskIsSaidOncePerDay() {
        var rules = NotificationRules()
        let list = [facts(0, nil, free: 12_000_000_000), facts(5, nil, free: 9_000_000_000), facts(3600, nil, free: 8_000_000_000), facts(86_400 + 5, nil, free: 8_000_000_000)]
        #expect(kinds(&rules, list) == [.diskFull, .diskFull])
    }

    @Test func everyNoticeOpensTheRoomItIsAbout() {
        #expect(NoticeKind.cutoffFailed.place.room == .battery)
        #expect(NoticeKind.diskFull.place.room == .cleanup)
        #expect(NoticeKind.update.place.room == .settings)
    }
}
