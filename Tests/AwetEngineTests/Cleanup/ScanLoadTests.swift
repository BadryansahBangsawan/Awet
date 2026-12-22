import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// Large folders: the window stays responsive, and stop means stop.
@MainActor
@Suite(.serialized)
struct ScanLoadTests {
    /// The longest time the main actor could not run anything else.
    private func longestStall(during work: @MainActor () async -> Void) async -> (stall: Duration, total: Duration) {
        let clock = ContinuousClock()
        var last = clock.now
        var worst = Duration.zero
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                worst = max(worst, last.duration(to: clock.now))
                last = clock.now
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        await Task.yield()
        let begin = clock.now
        await work()
        let total = begin.duration(to: clock.now)
        worst = max(worst, last.duration(to: clock.now))
        heartbeat.cancel()
        await heartbeat.value
        return (worst, total)
    }

    private func makeProject(_ sandbox: TestSandbox, files: Int) throws -> URL {
        let project = sandbox.home.appendingPathComponent("Projects/App")
        try makeFixtureFile(project.appendingPathComponent("package.json"), size: 10)
        try makeFixtureFile(project.appendingPathComponent("node_modules/a/package.json"))
        try fillWithEmptyFiles(project.appendingPathComponent("node_modules"), count: files)
        return project
    }

    @Test func scanningLargeFoldersLeavesTheMainActorFree() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let project = try makeProject(sandbox, files: 50_000)
        try fillWithEmptyFiles(sandbox.home.appendingPathComponent("Library/Application Support/Big"), count: 50_000)
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, projectFolders: [project], legacyCategories: []
        )

        let measured = await longestStall { await service.scan() }

        #expect(service.groups.allSatisfy { $0.state == .ready })
        #expect(service.items(.project).count == 1)
        #expect(measured.stall < .milliseconds(200), "stalled for \(measured.stall) of \(measured.total)")
    }

    @Test func movingAProjectFolderDoesNotRunOnTheMainThread() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        let project = try makeProject(sandbox, files: 1)
        let ranOnMain = LockedBox<[Bool]>([])
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, projectFolders: [project], legacyCategories: [],
            trash: { url in
                ranOnMain.withLock { $0.append(pthread_main_np() != 0) }
                return try sandbox.trash.trash(url)
            }
        )
        await service.scan()

        let result = await service.clean(service.items(.project))

        #expect(result.trashedBytes > 0)
        #expect(ranOnMain.withLock { $0 } == [false])
    }

    @Test func stoppingAScanStopsTheWalkItStarted() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }
        try fillWithEmptyFiles(sandbox.home.appendingPathComponent("Library/Application Support/Big"), count: 60_000)
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, legacyCategories: [])
        let before = processorSeconds()
        await service.scan()
        let whole = processorSeconds() - before

        let scan = Task { @MainActor in await service.scan() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.groups.first?.state == .scanning, "the walk has to be on its way")
        service.cancelScan()
        #expect(!service.isScanning)
        #expect(service.groups.allSatisfy { $0.state == .waiting && $0.items.isEmpty })
        let stopped = processorSeconds()
        await scan.value
        try await Task.sleep(for: .seconds(2))
        let spent = processorSeconds() - stopped

        #expect(spent < whole * 0.3, "\(spent) s of \(whole) s was still spent after the stop")
    }

    @Test func aStoppedCallerStopsItsDetachedWork() async {
        let caller = Task {
            await runDetached {
                let clock = ContinuousClock()
                let end = clock.now + .seconds(5)
                while !Task.isCancelled, clock.now < end { await Task.yield() }
                return Task.isCancelled
            }
        }
        caller.cancel()
        #expect(await caller.value)
    }
}
