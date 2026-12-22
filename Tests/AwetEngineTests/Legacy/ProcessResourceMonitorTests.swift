import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class ProcessResourceMonitorTests {
    private func reading(pid: Int32 = 42, start: UInt64 = 100, path: String = "/Applications/Example.app/Contents/MacOS/Example", cpu: UInt64 = 0, memory: UInt64 = 100, time: UInt64 = 1_000_000_000) -> ProcessResourceReading {
        ProcessResourceReading(pid: pid, startSeconds: start, startMicroseconds: 1,
                               executablePath: path, name: URL(fileURLWithPath: path).lastPathComponent,
                               cpuTicks: cpu, residentBytes: memory, sampledAt: time)
    }

    @Test func cPUIsNormalizedToTotalMachineCapacity() throws {
        let before = reading(cpu: 1_000_000_000)
        let after = reading(cpu: 3_000_000_000, time: 2_000_000_000)
        #expect(abs((try #require(ProcessResourceMath.cpuFraction(current: after, previous: before, processorCount: 8))) - (0.25)) <= 0.0001)
    }

    @Test func appleSiliconMachTicksAreConvertedBeforeDividingByNanoseconds() throws {
        let before = reading(cpu: 0)
        let after = reading(cpu: 24_000_000, time: 2_000_000_000)
        let fraction = ProcessResourceMath.cpuFraction(current: after, previous: before,
            processorCount: 8, nanosecondsPerTick: 125.0 / 3.0)
        #expect(abs((try #require(fraction)) - (0.125)) <= 0.0001)
    }

    @Test func firstSamplePIDReuseAndCounterResetDoNotProduceFalseSpikes() {
        let before = reading(cpu: 500)
        #expect((ProcessResourceMath.cpuFraction(current: before, previous: nil, processorCount: 8)) == nil)
        #expect((ProcessResourceMath.cpuFraction(current: reading(start: 101, cpu: 600, time: 2_000_000_000), previous: before, processorCount: 8)) == nil)
        #expect((ProcessResourceMath.cpuFraction(current: reading(cpu: 10, time: 2_000_000_000), previous: before, processorCount: 8)) == nil)
        #expect((ProcessResourceMath.cpuFraction(current: before, previous: before, processorCount: 8)) == nil)
        #expect((ProcessResourceMath.cpuFraction(current: reading(cpu: 600, time: 2_000_000_000), previous: before, processorCount: 0)) == nil)
        #expect((ProcessResourceMath.cpuFraction(current: reading(path: "/usr/bin/other", cpu: 600, time: 2_000_000_000), previous: before, processorCount: 8)) == nil)
    }

    @Test func nestedHelpersResolveToOutermostAppAndNonAppsStayUnattributed() {
        #expect((ProcessResourceMath.applicationPath(for: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")) == ("/Applications/Example.app"))
        #expect((ProcessResourceMath.applicationPath(for: "/Users/someone/My Apps/Example.APP/Contents/XPCServices/a.xpc/a")) == ("/Users/someone/My Apps/Example.APP"))
        #expect((ProcessResourceMath.applicationPath(for: "/usr/local/bin/example.app-helper")) == nil)
        #expect((ProcessResourceMath.applicationPath(for: "relative.app/helper")) == nil)
    }

    @Test func helpersAggregateMemoryAndIntervalCPUWithoutMixingAppCopies() throws {
        let oldMain = reading(cpu: 100)
        let oldHelper = reading(pid: 43, path: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", cpu: 100)
        let main = reading(cpu: 500_000_100, memory: 200, time: 2_000_000_000)
        let helper = reading(pid: 43, path: oldHelper.executablePath, cpu: 500_000_100, memory: 300, time: 2_000_000_000)
        let copy = reading(pid: 44, path: "/Users/test/Example.app/Contents/MacOS/Example", memory: 50)
        let result = ProcessResourceMath.consumers(readings: [main, helper, copy], previous: [oldMain.identity: oldMain, oldHelper.identity: oldHelper], processorCount: 4)
        #expect((result.count) == (2))
        let app = try #require(result.first { $0.applicationPath == "/Applications/Example.app" })
        #expect((app.name) == ("Example"))
        #expect((app.processCount) == (2))
        #expect((app.residentBytes) == (500))
        #expect(abs((try #require(app.cpuFraction)) - (0.25)) <= 0.0001)
        #expect(!(app.cpuIsPartial))
    }

    @Test func unknownPathsRemainDistinctAndNewHelperKeepsKnownCPUAsPartial() throws {
        let first = reading(path: "")
        let second = reading(pid: 43, path: "")
        #expect((ProcessResourceMath.consumers(readings: [first, second], previous: [:], processorCount: 8).count) == (2))
        let before = reading(cpu: 100)
        let helper = reading(pid: 43, path: "/Applications/Example.app/Contents/MacOS/Helper", time: 2_000_000_000)
        let result = ProcessResourceMath.consumers(readings: [reading(cpu: 500_000_100, time: 2_000_000_000), helper], previous: [before.identity: before], processorCount: 4)
        #expect((result.count) == (1))
        let group = try #require(result.first)
        #expect((group.processCount) == (2))
        #expect(abs((try #require(group.cpuFraction)) - (0.125)) <= 0.0001, "The measured member still counts")
        #expect(group.cpuIsPartial)
        let fresh = ProcessResourceMath.consumers(readings: [helper, reading(time: 2_000_000_000)], previous: [:], processorCount: 4)
        #expect((try #require(fresh.first).cpuFraction) == nil, "A group with no measured member stays unknown")
        #expect(try #require(fresh.first).cpuIsPartial)
    }

    @Test func changedProcessCountSeesStartsAndStopsButNotTheFirstSample() {
        let a = reading(pid: 1), b = reading(pid: 2), c = reading(pid: 3)
        #expect((ProcessResourceMath.changedProcessCount(readings: [a, b], previous: [:])) == (0))
        let previous = [a.identity: a, b.identity: b]
        #expect((ProcessResourceMath.changedProcessCount(readings: [a, b], previous: previous)) == (0))
        #expect((ProcessResourceMath.changedProcessCount(readings: [a, c], previous: previous)) == (2))
        #expect((ProcessResourceMath.changedProcessCount(readings: [reading(pid: 2, start: 101)], previous: previous)) == (3))
    }

    @Test func sortingAndSearchKeepMeasuredConsumersFirstAndUseStableTies() {
        let a = ProcessResourceConsumer(id: "a", name: "Browser", applicationPath: nil, cpuFraction: 0.5, residentBytes: 100, processCount: 1)
        let b = ProcessResourceConsumer(id: "b", name: "Editor", applicationPath: nil, cpuFraction: 0.1, residentBytes: 500, processCount: 1)
        let c = ProcessResourceConsumer(id: "c", name: "Browser", applicationPath: nil, cpuFraction: nil, residentBytes: 900, processCount: 1)
        #expect((ProcessResourceMath.sorted([c, b, a], by: .cpu).map(\.id)) == (["a", "b", "c"]))
        #expect((ProcessResourceMath.sorted([a, b, c], by: .memory).map(\.id)) == (["c", "b", "a"]))
        #expect((ProcessResourceMath.sorted([a, b, c], by: .cpu, search: " BROW ").map(\.id)) == (["a", "c"]))
        #expect(ProcessResourceMath.sorted([a], by: .cpu, search: "missing").isEmpty)
        #expect((ProcessResourceMath.sorted([a, b], by: .cpu, search: " \n").count) == (2))
        let tied = ProcessResourceConsumer(id: "d", name: a.name, applicationPath: nil, cpuFraction: a.cpuFraction, residentBytes: a.residentBytes, processCount: 1)
        #expect((ProcessResourceMath.sorted([tied, a], by: .cpu).map(\.id)) == (["a", "d"]))
    }
}
