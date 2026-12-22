import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class SystemMonitorMathTests {
    @Test func cPULoadSplitsTheTickDeltaIntoUserSystemAndIdle() throws {
        let previous = SystemMonitor.CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        // +30 user, +20 nice, +10 system, +40 idle = 100 ticks.
        let current = SystemMonitor.CPUTicks(user: 130, system: 60, idle: 840, nice: 70)

        let load = try #require(SystemMonitor.cpuLoad(from: previous, to: current))

        #expect(abs((load.user) - (0.5)) <= 1e-9, "Nice time counts as user time")
        #expect(abs((load.system) - (0.1)) <= 1e-9)
        #expect(abs((load.idle) - (0.4)) <= 1e-9)
        #expect(abs((load.total) - (0.6)) <= 1e-9)
    }

    @Test func cPULoadNeedsABaselineAndForwardProgress() {
        let zero = SystemMonitor.CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let sample = SystemMonitor.CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        #expect((SystemMonitor.cpuLoad(from: zero, to: sample)) == nil, "First sample has no baseline")
        #expect((SystemMonitor.cpuLoad(from: sample, to: sample)) == nil, "No ticks elapsed")
    }

    @Test func cPUHistoryKeepsTheNewestThirtySamplesOldestFirst() {
        var history: [Double] = []
        for value in 1...32 {
            history = SystemMonitor.appendingHistory(Double(value), to: history)
        }
        #expect((history.count) == (30))
        #expect((history.first) == (3))
        #expect((history.last) == (32))
    }

    @Test func memoryBreakdownMultipliesPageCountsByPageSize() {
        let breakdown = SystemMonitor.memoryBreakdown(
            wireCount: 10,
            activeCount: 20,
            compressorPageCount: 5,
            freeCount: 7,
            pageSize: 16_384
        )
        #expect((breakdown.wired) == (163_840))
        #expect((breakdown.active) == (327_680))
        #expect((breakdown.compressed) == (81_920))
        #expect((breakdown.free) == (114_688))
        #expect((breakdown.used) == (573_440), "Used stays active + wired + compressed")
    }
}
