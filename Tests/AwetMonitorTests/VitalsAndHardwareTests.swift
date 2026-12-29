import AwetCore
import Foundation
import Testing
@testable import AwetMonitor

@MainActor
private final class FakeVitalsClock: VitalsClock {
    final class Handle: VitalsTimerHandle {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    private(set) var intervals: [TimeInterval] = []
    private(set) var handles: [Handle] = []
    private var ticks: [@MainActor () -> Void] = []

    func schedule(every seconds: TimeInterval, tick: @escaping @MainActor () -> Void) -> VitalsTimerHandle {
        let handle = Handle()
        intervals.append(seconds)
        handles.append(handle)
        ticks.append(tick)
        return handle
    }

    func fire(_ index: Int = 0) {
        guard handles[index].cancelled == false else { return }
        ticks[index]()
    }
}

@MainActor
private final class ProbeBox {
    var counters: CPUCounters?
    var memory: (Int64, Int64) = (0, 0)
    var gpu: Double?
    var temperature: Double?
    var watts: Double?
    var calls = 0
}

@MainActor
private func makeService(clock: FakeVitalsClock, box: ProbeBox) -> LiveSystemService {
    LiveSystemService(dependencies: SystemDependencies(
        probe: HardwareProbe(
            cpuCounters: { box.calls += 1; return box.counters },
            memory: { box.memory },
            gpu: { box.gpu },
            smc: { (box.temperature, box.watts) }
        ),
        clock: clock,
        readProcesses: { [] },
        readLoginItems: { [] },
        setLoginItem: { _, _ in .failed },
        readSnapshots: { [] },
        deleteSnapshot: { _ in true },
        readProtection: { [] },
        openURL: { _ in },
        openMail: {}
    ))
}

@MainActor
private func settle() async {
    for _ in 0..<4 { await Task.yield() }
}

@MainActor
struct VitalsLifecycleTests {
    @Test func twoTokensShareOneTwoSecondTimerAndLastReleaseStopsIt() async {
        let clock = FakeVitalsClock()
        let box = ProbeBox()
        box.counters = CPUCounters(user: 150, system: 50, idle: 800, nice: 0)
        box.memory = (3_000, 8_000)
        box.gpu = 0.25
        box.temperature = 42
        box.watts = 12
        let service = makeService(clock: clock, box: box)

        var first: AnyObject? = service.startVitals()
        #expect(first != nil)
        #expect(clock.intervals == [2])
        #expect(clock.handles.count == 1)
        #expect(box.calls == 1)
        // The first reading has nothing to compare with, so there is no processor share to show yet.
        #expect(service.vitals == nil)

        var second: AnyObject? = service.startVitals()
        #expect(second != nil)
        #expect(clock.handles.count == 1, "A second token shares the running timer")
        #expect(box.calls == 1)

        box.counters = CPUCounters(user: 300, system: 100, idle: 1_600, nice: 0)
        clock.fire()
        #expect(box.calls == 2)
        #expect(abs((service.vitals?.cpu ?? -1) - 0.2) < 0.0001)

        second = nil
        await settle()
        #expect(clock.handles[0].cancelled == false, "One remaining token keeps sampling")
        clock.fire()
        #expect(box.calls == 3)

        #expect(service.vitals?.gpu == 0.25 && service.vitals?.memoryUsedBytes == 3_000 && service.vitals?.temperatureC == 42)

        first = nil
        await settle()
        #expect(clock.handles[0].cancelled == true)
        clock.fire()
        #expect(box.calls == 3, "A cancelled timer must not read hardware")
        #expect(service.vitals?.temperatureC == 42, "The last reading stays on screen")

        var restarted: AnyObject? = service.startVitals()
        #expect(restarted != nil)
        #expect(clock.intervals == [2, 2])
        #expect(clock.handles.count == 2)
        #expect(box.calls == 4)
        #expect(abs((service.vitals?.cpu ?? -1) - 0.2) < 0.0001, "A restart keeps the last share instead of showing 0")
        restarted = nil
        await settle()
        #expect(clock.handles[1].cancelled)
    }

    @Test func cpuBusyFractionUsesDeltaAndNice() {
        let before = CPUCounters(user: 100, system: 50, idle: 850, nice: 0)
        let after = CPUCounters(user: 130, system: 60, idle: 1_010, nice: 0)
        let busy = CPUUsage.busyFraction(previous: before, current: after)
        #expect(busy != nil)
        #expect(abs((busy ?? 0) - 0.2) < 0.0001)
        #expect(CPUUsage.busyFraction(previous: nil, current: after) == nil)
        #expect(CPUUsage.busyFraction(previous: after, current: after) == nil)
        #expect(CPUUsage.busyFraction(previous: after, current: before) == nil)
    }

    @Test func memoryUsedIsActiveWiredAndCompressed() {
        let used = MemoryUsage.usedBytes(activePages: 100, wiredPages: 40, compressedPages: 60, pageSize: 16_384)
        #expect(used == 200 * 16_384)
    }

    @Test func gpuPrefersDeviceUtilizationAndFallsBackToRenderOrTiler() {
        #expect(GPUUsage.fraction(from: ["Device Utilization %": 25, "Renderer Utilization %": 90]) == 0.25)
        #expect(GPUUsage.fraction(from: ["Renderer Utilization %": 40, "Tiler Utilization %": 65]) == 0.65)
        #expect(GPUUsage.fraction(from: ["Renderer Utilization %": 10]) == 0.10)
        #expect(GPUUsage.fraction(from: [:]) == nil)
        #expect(GPUUsage.fraction(from: ["Device Utilization %": 250]) == 1)
    }

    @Test func smcDecodesLittleEndianFloatAndBigEndianFixedPoint() {
        let pstr = SMCValue(type: SMCEncoding.fourCC("flt "), bytes: [0x0e, 0x96, 0x73, 0x41])
        #expect(abs((SMCEncoding.watts(pstr) ?? 0) - 15.224) < 0.01)
        let battery = SMCValue(type: SMCEncoding.fourCC("flt "), bytes: [0x00, 0x00, 0x1e, 0x42])
        #expect(SMCEncoding.temperature(battery) == 39.5)
        let sp78 = SMCValue(type: SMCEncoding.fourCC("sp78"), bytes: [0x27, 0x80])
        #expect(SMCEncoding.temperature(sp78) == 39.5)
        #expect(SMCEncoding.temperature(SMCValue(type: SMCEncoding.fourCC("ui8 "), bytes: [1])) == nil)
        #expect(SMCEncoding.temperature(SMCValue(type: SMCEncoding.fourCC("flt "), bytes: [0, 0, 0x48, 0x43])) == nil,
                "Huge float readings are rejected")
    }

    @Test func smcTemperatureIsTheBatteryOnlyNeverAChipKey() {
        let hot = SMCValue(type: SMCEncoding.fourCC("flt "), bytes: [0x00, 0x00, 0x1e, 0x42])
        var readKeys: [String] = []
        let value = SMCHardware.temperature { key in
            readKeys.append(key)
            return key == "TB0T" ? hot : nil
        }
        #expect(value == 39.5)
        #expect(readKeys == ["TB0T"])

        #expect(SMCHardware.temperature { $0 == "Tp05" ? hot : nil } == nil, "A chip key is not the battery")
    }
}

@MainActor
struct ChipInVitalsTests {
    private func service(_ clock: FakeVitalsClock, chip: @escaping @Sendable () -> ChipTemperature?) -> LiveSystemService {
        let busy = CPUTicks()
        return LiveSystemService(dependencies: SystemDependencies(
            probe: HardwareProbe(cpuCounters: { busy.next() }, memory: { (0, 0) }, gpu: { nil }, smc: { (31, nil) }, chip: chip),
            clock: clock, readProcesses: { [] }, readLoginItems: { [] }, setLoginItem: { _, _ in .failed }, readSnapshots: { [] },
            deleteSnapshot: { _ in true }, readProtection: { [] }, openURL: { _ in }, openMail: {}))
    }

    @Test func theChipIsReadOffTheMainThreadAndJoinsTheVitals() async {
        let clock = FakeVitalsClock()
        let service = service(clock) { Thread.isMainThread ? nil : ChipTemperature(cpuC: 61, gpuC: 50) }
        let token = service.startVitals()
        clock.fire()
        for _ in 0..<400 where service.vitals?.chip == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(service.vitals?.chip == ChipTemperature(cpuC: 61, gpuC: 50))
        #expect(service.vitals?.temperatureC == 31, "The battery keeps its own field")
        clock.fire()
        #expect(service.vitals?.chip != nil, "The last chip reading stays while the next one is on its way")
        _ = token
    }

    @Test func withoutASensorThereIsNoChipTemperature() async {
        let clock = FakeVitalsClock()
        let service = service(clock) { nil }
        let token = service.startVitals()
        clock.fire()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(service.vitals != nil)
        #expect(service.vitals?.chip == nil)
        _ = token
    }
}

@MainActor
private final class CPUTicks {
    private var ticks: UInt64 = 0
    func next() -> CPUCounters {
        ticks += 100
        return CPUCounters(user: ticks, system: 0, idle: ticks, nice: 0)
    }
}
