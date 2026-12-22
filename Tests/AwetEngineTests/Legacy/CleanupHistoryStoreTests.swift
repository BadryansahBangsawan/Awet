import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class CleanupHistoryStoreTests {
    private var directory: URL!

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanupHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    @Test func recordsWrittenBeforeTitleAndCategoryStillLoad() throws {
        let file = directory.appendingPathComponent("history.json")
        let legacy = """
        [
          {
            "date" : "2026-11-02T10:00:00Z",
            "freedBytes" : 2048,
            "source" : "scheduled"
          },
          {
            "date" : "2026-11-05T10:00:00Z",
            "freedBytes" : 4096,
            "source" : "manual"
          }
        ]
        """
        try Data(legacy.utf8).write(to: file)

        let records = CleanupHistoryStore(fileURL: file).load()

        #expect((records.map(\.freedBytes)) == ([4096, 2048]))
        #expect((records.map(\.source)) == ([.manual, .scheduled]))
        #expect((records.map(\.title)) == ([nil, nil]))
        #expect((records.map(\.category)) == ([nil, nil]))
    }

    @Test func aggregatesCountFreedBytesOnly() {
        let now = Date()
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: now) ?? now
        let records = [
            CleanupRecord(date: now, freedBytes: 1_000, source: .manual, trashedBytes: 50_000),
            CleanupRecord(date: now, freedBytes: 0, source: .scheduled, trashedBytes: 9_000),
            CleanupRecord(date: lastMonth, freedBytes: 7_000, source: .manual),
        ]

        #expect((CleanupRecord.totalFreed(records)) == (8_000), "trashed bytes stay in the Trash and are not freed space")
        #expect((CleanupRecord.totalFreed(CleanupRecord.thisMonth(records, now: now))) == (1_000), "this month counts only freed bytes from this month")
    }

    @Test func titleAndCategoryRoundTripThroughDisk() {
        let file = directory.appendingPathComponent("history.json")
        CleanupHistoryStore(fileURL: file).record(
            freedBytes: 1_000,
            source: .manual,
            title: "User Cache",
            category: .userCache
        )

        let loaded = CleanupHistoryStore(fileURL: file).load()

        #expect((loaded.count) == (1))
        #expect((loaded.first?.title) == ("User Cache"))
        #expect((loaded.first?.category) == (.userCache))
    }

    @Test func unknownCategoryDoesNotDiscardTheHistory() throws {
        let file = directory.appendingPathComponent("history.json")
        let json = """
        [
          {
            "category" : "Withdrawn Category",
            "date" : "2026-11-05T10:00:00Z",
            "freedBytes" : 4096,
            "source" : "manual",
            "title" : "Old"
          }
        ]
        """
        try Data(json.utf8).write(to: file)

        let records = CleanupHistoryStore(fileURL: file).load()

        #expect((records.count) == (1))
        #expect((records.first?.category) == nil)
        #expect((records.first?.title) == ("Old"))
    }

    @Test func thisMonthKeepsOnlyRecordsInTheCurrentCalendarMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12)))
        let records = [
            record(year: 2026, month: 12, day: 1, bytes: 1, calendar: calendar),
            record(year: 2026, month: 11, day: 30, bytes: 10, calendar: calendar),
            record(year: 2026, month: 11, day: 1, bytes: 100, calendar: calendar),
            record(year: 2026, month: 10, day: 31, bytes: 1_000, calendar: calendar),
            record(year: 2025, month: 11, day: 18, bytes: 10_000, calendar: calendar),
        ]

        let thisMonth = CleanupRecord.thisMonth(records, now: now, calendar: calendar)

        #expect((thisMonth.map(\.freedBytes)) == ([10, 100]))
        #expect((CleanupRecord.totalFreed(thisMonth)) == (110))
    }

    @Test func totalFreedSaturatesInsteadOfOverflowing() {
        let records = [
            CleanupRecord(date: Date(timeIntervalSince1970: 1), freedBytes: .max, source: .manual),
            CleanupRecord(date: Date(timeIntervalSince1970: 2), freedBytes: 5, source: .manual),
        ]
        #expect((CleanupRecord.totalFreed(records)) == (.max))
    }

    private func record(year: Int, month: Int, day: Int, bytes: Int64, calendar: Calendar) -> CleanupRecord {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 1))!
        return CleanupRecord(date: date, freedBytes: bytes, source: .manual)
    }
}
