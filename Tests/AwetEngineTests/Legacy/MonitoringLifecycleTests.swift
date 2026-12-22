import Testing
import Foundation
@testable import AwetEngine

@MainActor
@Suite(.serialized) final class MonitoringLifecycleTests {
    @Test func repeatedActivationDoesNotLeakSubscriptionsAndLastOwnerStopsSampling() {
        var samples = 0
        let monitor = SystemMonitor(sampleAction: { samples += 1 })
        let page = UUID()
        monitor.start(owner: page, interval: 1.5)
        monitor.start(owner: page, interval: 1.5)
        #expect((samples) == (1))
        #expect(monitor.isSampling)
        monitor.stop(owner: page)
        #expect(!(monitor.isSampling))
        monitor.stop(owner: page)
        #expect(!(monitor.isSampling))
    }

    @Test func leavingPerformanceKeepsOnlyMenuBarIntervalUntilMenuBarStops() {
        let monitor = SystemMonitor(sampleAction: {})
        let page = UUID(), menuBar = UUID(), popover = UUID()
        monitor.start(owner: menuBar)
        monitor.start(owner: page, interval: 1.5)
        monitor.start(owner: popover)
        #expect((monitor.samplingInterval) == (1.5))
        monitor.stop(owner: page)
        #expect(monitor.isSampling)
        #expect((monitor.samplingInterval) == (2))
        monitor.stop(owner: popover)
        #expect(monitor.isSampling)
        monitor.stop(owner: menuBar)
        #expect(!(monitor.isSampling))
        #expect((monitor.samplingInterval) == nil)
    }

    @Test func queuedTimerCannotSampleAfterLastOwnerLeaves() async throws {
        var samples = 0
        let monitor = SystemMonitor(sampleAction: { samples += 1 })
        let owner = UUID()
        monitor.start(owner: owner, interval: 0.1)
        try await Task.sleep(nanoseconds: 250_000_000)
        #expect((samples) > (1))
        monitor.stop(owner: owner)
        let stoppedCount = samples
        try await Task.sleep(nanoseconds: 250_000_000)
        #expect((samples) == (stoppedCount))
    }

    @Test func pausingKeepsTheLastSampleAndResumingResetsTheBaseline() async throws {
        let monitor = ProcessResourceMonitor()
        monitor.setActive(true)
        for _ in 0..<100 where monitor.consumers.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(!(monitor.consumers.isEmpty), "Native read-only sample should include this test host")
        let shown = monitor.consumers.map(\.id)
        monitor.setActive(false)
        #expect(!(monitor.isSampling))
        #expect((monitor.consumers.map(\.id)) == (shown), "Pausing keeps the last sample on screen")
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect((monitor.consumers.map(\.id)) == (shown), "Cancelled work must not publish after pausing")
        monitor.setActive(true)
        #expect(monitor.isWarmingUp, "Resuming starts from a fresh baseline")
        #expect((monitor.consumers.map(\.id)) == (shown), "The last sample stays until the next one arrives")
        monitor.setActive(false)
    }
}
