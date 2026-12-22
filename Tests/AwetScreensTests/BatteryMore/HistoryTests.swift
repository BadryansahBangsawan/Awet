import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct HistoryTests {
    private let now = Demo.now

    private func sample(hoursAgo: Double, level: Double, limit: Int = 80) -> BatterySample {
        BatterySample(date: now.addingTimeInterval(-hoursAgo * 3600), level: level, limit: limit, watts: 0, temperatureC: 30)
    }

    @Test func aRangeStartsAtMidnight() {
        #expect(HistoryRange.day.since(now) == Calendar.current.startOfDay(for: now))
        let week = HistoryRange.week.since(now)
        #expect(Calendar.current.dateComponents([.day], from: week, to: Calendar.current.startOfDay(for: now)).day == 6)
    }

    @Test func theSeriesSpreadsRecordsOverTheDayAndDropsOlderOnes() {
        let series = HistorySeries(
            range: .day, samples: [sample(hoursAgo: 0, level: 64), sample(hoursAgo: 40, level: 10), sample(hoursAgo: 2, level: 60)],
            now: now, limit: 90)
        #expect(series.levels.count == HistorySeries.count && series.samples.count == 2)
        // 11.36 to 13.36 of a 24 hour day.
        #expect(abs(series.first - 11.6 / 24) < 0.001 && abs(series.last - 13.6 / 24) < 0.001)
        #expect(series.sample(at: series.last)?.level == 64)
        #expect(series.sample(at: 0.1) == nil)
        #expect(series.limits.last == 90 && series.limits.first == 80)
    }

    @Test func noRecordsGiveAnEmptySeries() {
        let series = HistorySeries(range: .all, samples: [], now: now, limit: 80)
        #expect(series.isEmpty && series.sample(at: 0.5) == nil)
    }

    @Test func aLongRangeMarksOnlyTheTroubles() async {
        let events = await DemoBattery().events(since: now)
        #expect(HistoryMark.onCurve(events, range: .day).count == 4)
        #expect(HistoryMark.onCurve(events, range: .month).map(\.event.kind) == [.heatPaused])
    }
}
