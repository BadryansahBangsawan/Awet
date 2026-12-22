import AwetCore
import Foundation
import Testing
@testable import AwetScreens

private func rule(
    _ start: Int, _ end: Int, days: Set<Int> = [2], limit: Int = 80, place: PlaceKind = .work, enabled: Bool = true
) -> ChargeRule {
    ChargeRule(place: place, days: days, startMinute: start, endMinute: end, limit: limit, resume: limit - 10, enabled: enabled)
}

struct ScheduleMathTests {
    @Test func segmentsCoverTheDayAndTheShorterRuleWins() {
        let office = rule(420, 870), trip = rule(600, 660, limit: 100, place: .travel)
        // Listed first on purpose: the order in the list does not decide.
        let segments = ScheduleMath.segments([trip, office], day: 2, fallback: 75)
        #expect(segments.map(\.start) == [0, 420, 600, 660, 870])
        #expect(segments.map(\.end) == [420, 600, 660, 870, 1440])
        #expect(segments.map(\.limit) == [75, 80, 100, 80, 75])
        #expect(ScheduleMath.segments([rule(420, 870, enabled: false)], day: 2, fallback: 75).map(\.limit) == [75])
    }

    @Test func limitsSnapToFiveAndTimesToAQuarter() {
        #expect(ScheduleMath.snapLimit(82.4) == 80 && ScheduleMath.snapLimit(83) == 85)
        #expect(ScheduleMath.snapLimit(12) == 50 && ScheduleMath.snapLimit(140) == 100)
        #expect(ScheduleMath.snapTime(427) == 420 && ScheduleMath.snapTime(428) == 435)
    }

    @Test func aNewLimitKeepsTheResumeGap() {
        let changed = ScheduleMath.limited(rule(0, 60), to: 60)
        #expect(changed.limit == 60 && changed.resume == 50)
    }

    @Test func movingAnEdgeChangesBothNeighboursAndKeepsAQuarterHour() {
        let office = rule(420, 870), trip = rule(870, 990, place: .travel)
        let segments = ScheduleMath.segments([office, trip], day: 2, fallback: 80)
        let moved = ScheduleMath.moveEdge([office, trip], between: segments[1], and: segments[2], to: 907)
        #expect(moved.first { $0.id == office.id }?.endMinute == 900)
        #expect(moved.first { $0.id == trip.id }?.startMinute == 900)
        let squeezed = ScheduleMath.moveEdge([office, trip], between: segments[1], and: segments[2], to: 2000)
        #expect(squeezed.first { $0.id == trip.id }?.startMinute == 975)
    }

    @Test func overlapsAreFoundAcrossMidnightAndSundayNight() {
        let sunday = rule(1380, 120, days: [7]), monday = rule(60, 180, days: [1])
        let found = ScheduleMath.overlaps(monday, in: [sunday, monday])
        #expect(found.map(\.rule.id) == [sunday.id])
        #expect(found.first?.otherWins == false)
        #expect(ScheduleMath.overlaps(sunday, in: [sunday, monday]).first?.otherWins == true)
        #expect(ScheduleMath.overlaps(rule(120, 180, days: [1]), in: [sunday]).isEmpty)
    }
}

@MainActor
struct ScheduleModelTests {
    @Test func aDragShowsAtOnceAndReachesTheServiceOnDrop() async {
        let battery = DemoBattery()
        battery.rules = [rule(420, 870)]
        let model = ScheduleModel(battery: battery)
        model.setLimit(model.segments(day: 2)[1], to: 60)
        #expect(model.segments(day: 2)[1].limit == 60 && battery.rules[0].limit == 80)
        await model.commit()
        #expect(battery.rules[0].limit == 60 && model.draft.isEmpty)
    }

    @Test func aStretchWithoutARuleSetsTheGeneralLimit() async {
        let battery = DemoBattery()
        battery.rules = [rule(420, 870)]
        let model = ScheduleModel(battery: battery)
        model.setLimit(model.segments(day: 2)[0], to: 70)
        #expect(model.segments(day: 2)[0].limit == 70)
        await model.commit()
        #expect(battery.settings.limit == 70 && model.draftLimit == nil)
    }
}
