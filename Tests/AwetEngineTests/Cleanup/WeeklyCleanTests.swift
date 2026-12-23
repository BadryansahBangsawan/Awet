import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// The weekly run happens with nobody watching.
@MainActor
struct WeeklyCleanTests {
    /// A Monday-morning schedule, with the clock two weeks past the last slot.
    @MainActor
    private struct Week {
        let sandbox: TestSandbox
        let defaults: MemoryDefaults
        let clock = LockedBox(Date(timeIntervalSince1970: 1_767_000_000))

        init() throws {
            sandbox = try TestSandbox()
            defaults = MemoryDefaults()
        }

        func service(
            _ categories: Set<CleaningCategory> = [.userCache, .largeFiles],
            projects: [URL] = [],
            running: @escaping () -> Set<String> = { [] },
            hasDiskAccess: @escaping () -> Bool = { true },
            beforeGroup: (@Sendable (JunkKind) async -> Void)? = nil
        ) -> LiveCleanupService {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
            return makeCleanupService(
                sandbox: sandbox, defaults: defaults, projectFolders: projects, engineCategories: categories,
                runningIdentifiers: running, hasDiskAccess: hasDiskAccess, now: { [clock] in clock.withLock { $0 } },
                calendar: calendar, beforeGroup: beforeGroup
            )
        }

        func passTwoWeeks() { clock.withLock { $0 = $0.addingTimeInterval(14 * 86_400) } }

        func cache(_ name: String = "App") throws -> URL {
            try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/\(name)/data.bin"))
        }

        func cleanUp() {
            sandbox.cleanUp()
        }
    }

    private let mondayMorning = CleanSchedule(enabled: true, weekday: 1, minute: 600)

    @Test func itOnlyTakesTickedJunkAndPutsAllOfItInTheTrash() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let home = week.sandbox.home
        let cache = try week.cache()
        let gradle = try makeFixtureFile(home.appendingPathComponent(".gradle/caches/a.bin"))
        let slack = home.appendingPathComponent("Library/Application Support/Slack")
        try makeFixtureFile(slack.appendingPathComponent("GPUCache/a.bin"))
        try makeFixtureFile(slack.appendingPathComponent("Code Cache/a.bin"))
        let personal = try makeSparseFile(home.appendingPathComponent("Downloads/Video.bin"), size: 101 * 1024 * 1024)
        let unticked = try makeFixtureFile(home.appendingPathComponent(".m2/repository/org/keep.jar"))
        let openApp = try week.cache("com.spotify.client")
        let project = home.appendingPathComponent("Projects/App")
        try makeFixtureFile(project.appendingPathComponent("package.json"), size: 10)
        let packages = try makeFixtureFile(project.appendingPathComponent("node_modules/a/package.json"))
        for path in ["node_modules/a/package.json", "node_modules/a", "node_modules", "package.json"] {
            try setModifiedDaysAgo(project.appendingPathComponent(path), 400)
        }
        let service = week.service(projects: [project], running: { ["com.spotify.client"] })
        defer { service.setSchedule(CleanSchedule()) }
        service.setSchedule(mondayMorning)
        #expect(await service.runScheduledCleanIfDue() == false)
        week.passTwoWeeks()

        #expect(await service.runScheduledCleanIfDue() == true)
        #expect(await service.runScheduledCleanIfDue() == false)

        #expect(service.items(.project).first?.suggested == true)
        for stays in [personal, unticked, openApp, packages] { #expect(exists(stays), "\(stays.path) is gone") }
        let gone = [
            cache.deletingLastPathComponent(), gradle.deletingLastPathComponent(),
            slack.appendingPathComponent("GPUCache"), slack.appendingPathComponent("Code Cache"),
        ]
        for folder in gone { #expect(!exists(folder)) }
        #expect(Set(week.sandbox.trash.movedPaths) == Set(gone.map(\.path)))
        #expect(service.history.count == 1)
        #expect(service.history.first?.freedBytes == 0)
        #expect(service.history.first?.trashedBytes == 16_384)
        #expect(service.lastScheduledClean?.trashedBytes == 16_384)
        #expect(service.lastScheduledClean?.failures == 0)
    }

    @Test func stoppingItsScanRemovesNothingAndUsesUpTheWeek() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let file = try week.cache()
        let running = LockedBox<LiveCleanupService?>(nil)
        let service = week.service(beforeGroup: { kind in
            if kind == .developer { await running.withLock { $0 }?.cancelScan() }
        })
        running.withLock { $0 = service }
        defer { running.withLock { $0 = nil } }
        defer { service.setSchedule(CleanSchedule()) }
        service.setSchedule(mondayMorning)
        week.passTwoWeeks()

        #expect(await service.runScheduledCleanIfDue() == true)

        #expect(service.items(.cache).count == 1, "the first tile was ready before the stop")
        #expect(service.lastScheduledClean == nil)
        #expect(exists(file))
        #expect(week.sandbox.trash.movedPaths.isEmpty)
        #expect(await service.runScheduledCleanIfDue() == false)
    }

    @Test func switchingItOffDuringItsScanRemovesNothing() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let file = try week.cache()
        let running = LockedBox<LiveCleanupService?>(nil)
        let service = week.service(beforeGroup: { kind in
            if kind == .developer { await running.withLock { $0 }?.setSchedule(CleanSchedule()) }
        })
        running.withLock { $0 = service }
        defer { running.withLock { $0 = nil } }
        defer { service.setSchedule(CleanSchedule()) }
        service.setSchedule(mondayMorning)
        week.passTwoWeeks()

        #expect(await service.runScheduledCleanIfDue() == false)

        #expect(exists(file))
        #expect(week.sandbox.trash.movedPaths.isEmpty)
        #expect(service.lastScheduledClean == nil)
    }

    @Test func aScanTheUserStartsMeanwhileRemovesNothing() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let file = try week.cache()
        let running = LockedBox<LiveCleanupService?>(nil)
        let started = LockedBox(false)
        let service = week.service(beforeGroup: { kind in
            guard kind == .developer, started.withLock({ was in defer { was = true }; return !was }) else { return }
            await running.withLock { $0 }?.scan()
        })
        running.withLock { $0 = service }
        defer { running.withLock { $0 = nil } }
        defer { service.setSchedule(CleanSchedule()) }
        service.setSchedule(mondayMorning)
        week.passTwoWeeks()

        #expect(await service.runScheduledCleanIfDue() == false)

        #expect(exists(file))
        #expect(week.sandbox.trash.movedPaths.isEmpty)
    }

    @Test func itWaitsWhileTheServiceIsBusyOrHasNoAccess() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let file = try week.cache()
        let hasAccess = LockedBox(true)
        let service = week.service(hasDiskAccess: { hasAccess.withLock { $0 } })
        defer { service.setSchedule(CleanSchedule()) }
        service.setSchedule(mondayMorning)
        week.passTwoWeeks()

        service.isScanning = true
        #expect(await service.runScheduledCleanIfDue() == false)
        service.isScanning = false
        hasAccess.withLock { $0 = false }
        #expect(await service.runScheduledCleanIfDue() == false)
        hasAccess.withLock { $0 = true }
        #expect(exists(file))

        #expect(await service.runScheduledCleanIfDue() == true)
        #expect(!exists(file))
    }

    @Test func aSlotMissedWhileTheAppWasClosedRunsAfterTheNextStart() async throws {
        let week = try Week()
        defer { week.cleanUp() }
        let file = try week.cache()
        let before = week.service()
        before.setSchedule(mondayMorning)
        week.passTwoWeeks()

        let after = week.service()
        defer { after.setSchedule(CleanSchedule()) }
        #expect(await after.runScheduledCleanIfDue() == true)
        #expect(!exists(file))

        let restarted = week.service()
        #expect(await restarted.runScheduledCleanIfDue() == false)
    }
}
