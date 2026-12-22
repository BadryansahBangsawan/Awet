import AwetCore
import Darwin
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct ScanResponsivenessTests {
    @Test func scanningFiftyThousandFilesDoesNotBlockTheMainActor() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        let fixture = sandbox.home.appendingPathComponent(
            "Library/Application Support/BigFixture",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let fileCount = 50_000
        for index in 0..<fileCount {
            let path = fixture.appendingPathComponent("file\(index)").path
            let descriptor = open(path, O_CREAT | O_WRONLY, mode_t(0o644))
            if descriptor >= 0 {
                close(descriptor)
            } else {
                throw TestFailure("cannot create fixture file \(path)")
            }
        }

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: []
        )
        let clock = ContinuousClock()
        var heartbeats = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                heartbeats += 1
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        let scanTask = Task { @MainActor in await service.scan() }
        var lastTick = clock.now
        var maxGap = Duration.zero
        var ticks = 0
        var sawScanning = false
        let started = clock.now

        while true {
            await Task.yield()
            let now = clock.now
            let gap = lastTick.duration(to: now)
            if gap > maxGap { maxGap = gap }
            lastTick = now
            ticks += 1
            if service.isScanning { sawScanning = true }
            if sawScanning && !service.isScanning { break }
            if started.duration(to: now) > .seconds(30) { break }
        }
        await scanTask.value
        let total = started.duration(to: clock.now)
        heartbeat.cancel()
        await heartbeat.value

        #expect(sawScanning)
        #expect(ticks > 5)
        #expect(heartbeats > 10, "main actor ran only \(heartbeats) heartbeats during a \(total) scan")
        #expect(service.groups.allSatisfy { $0.state == .ready })
        #expect(maxGap < total / 2, "main actor stalled for \(maxGap) during a \(total) scan")
        #expect(maxGap < Duration.milliseconds(500), "main actor stalled for \(maxGap) during a \(total) scan")
    }
}
