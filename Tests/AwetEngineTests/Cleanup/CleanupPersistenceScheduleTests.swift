import AwetCore
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct CleanupPersistenceScheduleTests {
    @Test func historyExclusionsAndSchedulePersistAcrossInstances() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let historyURL = sandbox.root.appendingPathComponent("history.json")
        let historyStoreURL = sandbox.root.appendingPathComponent("history2.json")
        let attachment = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Mail Downloads/recover.bin"),
            size: 8192
        )
        let excludedCache = try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Caches/Kept/data.bin")
        ).deletingLastPathComponent()

        let first = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [.mailAttachments],
            historyFileURL: historyURL
        )
        #expect(first.history.isEmpty)
        #expect(first.excludedPaths.isEmpty)
        #expect(!first.schedule.enabled)

        await first.scan()
        let item = try #require(first.items(.mail).first)
        let cleaned = await first.clean([item])
        #expect(cleaned.failures.isEmpty)
        #expect(first.history.count == 1)
        #expect(first.history.first?.trashedBytes == item.bytes)

        first.exclude(excludedCache.path)
        #expect(first.excludedPaths.contains(excludedCache.path))
        let schedule = CleanSchedule(enabled: true, weekday: 3, minute: 615)
        first.setSchedule(schedule)

        // A fresh instance reads history, exclusions and schedule from disk.
        let second = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [.userCache],
            historyFileURL: historyURL
        )
        defer { second.setSchedule(CleanSchedule()) }
        defer { first.setSchedule(CleanSchedule()) }
        #expect(second.history.count == 1)
        #expect(second.history.first?.trashedBytes == item.bytes)
        #expect(second.excludedPaths.contains(excludedCache.path))
        #expect(second.schedule == schedule)

        await second.scan()
        let cacheItems = second.groups.first { $0.kind == .cache }?.items ?? []
        #expect(!cacheItems.contains { $0.paths.contains { $0.path == excludedCache.path } })

        second.include(excludedCache.path)
        #expect(second.excludedPaths.isEmpty)
        let third = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            historyFileURL: historyURL
        )
        #expect(third.excludedPaths.isEmpty)
        #expect(third.schedule == schedule)
        third.setSchedule(CleanSchedule())

        // Out-of-range schedule values are clamped.
        second.setSchedule(CleanSchedule(enabled: false, weekday: 99, minute: 5000))
        #expect(second.schedule.weekday == 7)
        #expect(second.schedule.minute == 23 * 60 + 59)

        // History caps at the newest 200 records.
        let store = CleanRecordStore(fileURL: historyStoreURL)
        for index in 0..<205 {
            store.append(CleanRecord(
                date: Date(timeIntervalSince1970: Double(index)),
                title: "Bersihkan",
                freedBytes: Int64(index),
                trashedBytes: 0
            ))
        }
        let loaded = store.load()
        #expect(loaded.count == 200)
        #expect(loaded.first?.freedBytes == 204)
    }
}
