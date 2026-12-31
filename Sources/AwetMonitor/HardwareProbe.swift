import AwetCore
import Darwin
import Foundation
import IOKit

struct CPUCounters: Equatable, Sendable {
    var user: UInt64
    var system: UInt64
    var idle: UInt64
    var nice: UInt64

    var total: UInt64 { user &+ system &+ idle &+ nice }
}

enum CPUUsage {
    /// Busy share of CPU time between two counter snapshots, 0...1.
    static func busyFraction(previous: CPUCounters?, current: CPUCounters) -> Double? {
        guard let previous, current.total > previous.total else { return nil }
        let totalDelta = Double(current.total &- previous.total)
        let idleDelta = Double(current.idle &- previous.idle)
        return min(1, max(0, (totalDelta - idleDelta) / totalDelta))
    }
}

enum MemoryUsage {
    /// Active + wired + compressed, as Activity Monitor counts used memory.
    static func usedBytes(activePages: UInt64, wiredPages: UInt64, compressedPages: UInt64, pageSize: UInt64) -> Int64 {
        let pages = activePages &+ wiredPages &+ compressedPages
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? Int64.max : Int64(clamping: bytes)
    }
}

enum GPUUsage {
    static func fraction(from statistics: [String: Any]) -> Double? {
        func number(_ key: String) -> Double? {
            if let value = statistics[key] as? NSNumber { return value.doubleValue }
            if let value = statistics[key] as? Double { return value }
            if let value = statistics[key] as? Int { return Double(value) }
            return nil
        }
        let device = number("Device Utilization %")
        let renderer = number("Renderer Utilization %")
        let tiler = number("Tiler Utilization %")
        guard let value = device ?? [renderer, tiler].compactMap({ $0 }).max() else { return nil }
        return min(1, max(0, value / 100))
    }

    static func live() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let properties = unmanaged?.takeRetainedValue() as? [String: Any],
                  let statistics = properties["PerformanceStatistics"] as? [String: Any],
                  let value = fraction(from: statistics)
            else { continue }
            best = max(best ?? 0, value)
        }
        return best
    }
}

struct HardwareProbe {
    var cpuCounters: () -> CPUCounters?
    var memory: () -> (used: Int64, total: Int64)
    var gpu: () -> Double?
    var smc: () -> (temperature: Double?, watts: Double?)
    /// Blocks, so the service calls it on a queue of its own.
    var chip: @Sendable () -> ChipTemperature? = { nil }

    static let live = HardwareProbe(
        cpuCounters: { readCPUCounters() },
        memory: { readMemory() },
        gpu: { GPUUsage.live() },
        smc: { SMCHardware.read() },
        chip: { thermometer.read() }
    )

    private static let thermometer = LiveChipThermometer()

    private static func readCPUCounters() -> CPUCounters? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUCounters(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    private static func readMemory() -> (used: Int64, total: Int64) {
        let total = Int64(clamping: ProcessInfo.processInfo.physicalMemory)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, total) }
        let used = MemoryUsage.usedBytes(
            activePages: UInt64(stats.active_count),
            wiredPages: UInt64(stats.wire_count),
            compressedPages: UInt64(stats.compressor_page_count),
            pageSize: UInt64(vm_kernel_page_size)
        )
        return (used, total)
    }
}
