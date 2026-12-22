import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class ScheduleConfigTests {
    /// Shape written by builds before weekday/hour existed.
    private let oldShapeJSON = """
    {"isEnabled":true,"interval":"Weekly","autoClean":true,"autoPurge":false,\
    "categoriesToScan":["System Junk","User Cache"],"lastRunDate":785000000,\
    "notifyOnCompletion":false,"minimumCleanSize":52428800}
    """

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    // MARK: - Decoding old configs

    @Test func oldConfigDecodesWithDefaultWeekdayAndHour() throws {
        let config = try JSONDecoder().decode(ScheduleConfig.self, from: Data(oldShapeJSON.utf8))

        #expect((config.weekday) == (1))
        #expect((config.hour) == (10))
        #expect(config.isEnabled)
        #expect((config.interval) == (.weekly))
        #expect(config.autoClean)
        #expect((config.categoriesToScan) == ([.systemJunk, .userCache]))
        #expect((config.lastRunDate) == (Date(timeIntervalSinceReferenceDate: 785_000_000)))
        #expect(!(config.notifyOnCompletion))
        #expect((config.minimumCleanSize) == (52_428_800))
    }

    @Test func oldConfigWithARemovedCategoryKeepsItsScheduleAndResetsCategories() throws {
        let json = oldShapeJSON.replacingOccurrences(of: "\"User Cache\"", with: "\"Trash Bins\"")

        let config = try JSONDecoder().decode(ScheduleConfig.self, from: Data(json.utf8))

        #expect(config.isEnabled)
        #expect((config.interval) == (.weekly))
        #expect((config.categoriesToScan) == (CleaningCategory.scannable))
    }

    @Test func outOfRangeWeekdayAndHourFallBackToDefaults() throws {
        let json = oldShapeJSON.replacingOccurrences(of: "}", with: ",\"weekday\":9,\"hour\":24}")

        let config = try JSONDecoder().decode(ScheduleConfig.self, from: Data(json.utf8))

        #expect((config.weekday) == (1))
        #expect((config.hour) == (10))
    }

    @Test func weekdayAndHourSurviveARoundTrip() throws {
        var config = ScheduleConfig()
        config.weekday = 4
        config.hour = 21

        let decoded = try JSONDecoder().decode(ScheduleConfig.self, from: JSONEncoder().encode(config))

        #expect((decoded.weekday) == (4))
        #expect((decoded.hour) == (21))
    }

    // MARK: - Restoring from storage

    @Test func restoredConfigResetsWithdrawnCategories() throws {
        let json = oldShapeJSON.replacingOccurrences(of: "\"User Cache\"", with: "\"Universal Binaries\"")

        let config = SchedulerService.restoredConfig(from: Data(json.utf8), now: date("2026-11-18T12:00:00Z"))

        #expect(config.isEnabled)
        #expect((config.categoriesToScan) == (CleaningCategory.scannable))
    }

    @Test func restoredConfigDropsAPastNextRunDate() throws {
        let now = date("2026-11-18T12:00:00Z")
        var saved = ScheduleConfig()
        saved.isEnabled = true
        saved.lastRunDate = now.addingTimeInterval(-86_400)
        saved.nextRunDate = now.addingTimeInterval(-10)

        let config = SchedulerService.restoredConfig(from: try JSONEncoder().encode(saved), now: now)

        #expect(config.isEnabled)
        #expect((config.nextRunDate) == nil)
        #expect((config.lastRunDate) == nil)
    }

    @Test func restoredConfigFallsBackToDefaultsForMissingOrUnreadableData() {
        #expect(!(SchedulerService.restoredConfig(from: nil, now: Date()).isEnabled))
        #expect(!(SchedulerService.restoredConfig(from: Data("not json".utf8), now: Date()).isEnabled))
    }

    // MARK: - Next run date

    @Test func weeklyRunsOnTheNextMatchingWeekdayAndHour() {
        var config = ScheduleConfig()
        config.interval = .weekly
        config.weekday = 1
        config.hour = 10

        // 2026-11-18 is a Wednesday.
        let next = SchedulerService.nextRunDate(for: config, now: date("2026-11-18T12:00:00Z"), calendar: utc)

        #expect((next) == (date("2026-11-22T10:00:00Z")))
    }

    @Test func weeklyRunsLaterTheSameDayWhenTheHourIsStillAhead() {
        var config = ScheduleConfig()
        config.interval = .weekly
        config.weekday = 4
        config.hour = 13

        let next = SchedulerService.nextRunDate(for: config, now: date("2026-11-18T12:00:00Z"), calendar: utc)

        #expect((next) == (date("2026-11-18T13:00:00Z")))
    }

    @Test func weeklyAtTheExactRunTimeSchedulesTheFollowingWeek() {
        var config = ScheduleConfig()
        config.interval = .weekly
        config.weekday = 1
        config.hour = 10

        let next = SchedulerService.nextRunDate(for: config, now: date("2026-11-22T10:00:00Z"), calendar: utc)

        #expect((next) == (date("2026-11-29T10:00:00Z")))
    }

    @Test func nonWeeklyIntervalsStillCountFromTheLastRun() {
        var config = ScheduleConfig()
        config.interval = .daily
        let now = date("2026-11-18T12:00:00Z")

        #expect((SchedulerService.nextRunDate(for: config, now: now, calendar: utc)) == (date("2026-11-19T12:00:00Z")))

        config.lastRunDate = date("2026-11-18T08:00:00Z")
        #expect((SchedulerService.nextRunDate(for: config, now: now, calendar: utc)) == (date("2026-11-19T08:00:00Z")))
    }

    // MARK: - Display

    @Test func weekdaySymbolComesFromTheCalendarLocale() {
        var config = ScheduleConfig()
        #expect((config.weekdaySymbol(calendar: utc)) == ("Sunday"))

        config.weekday = 7
        #expect((config.weekdaySymbol(calendar: utc)) == ("Saturday"))

        var french = utc
        french.locale = Locale(identifier: "fr_FR")
        config.weekday = 1
        #expect((config.weekdaySymbol(calendar: french)) == ("dimanche"))
    }
}
