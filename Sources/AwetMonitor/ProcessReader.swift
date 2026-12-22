import AwetCore
import Darwin
import Foundation

struct ProcessSampleReading: Sendable, Equatable {
    var pid: Int32
    var startSeconds: UInt64
    var startMicroseconds: UInt64
    var path: String
    var name: String
    var cpuTicks: UInt64
    var residentBytes: Int64
    var sampledAt: UInt64

    var identity: String { "\(pid):\(startSeconds):\(startMicroseconds)" }
}

struct AppMetadata: Equatable {
    var bundleID: String?
    var displayName: String?
}

enum ProcessGrouping {
    static let maxTopProcesses = 12

    /// The outermost app bundle owns nested helpers, XPC services and embedded apps.
    static func applicationPath(for executablePath: String) -> String? {
        guard executablePath.hasPrefix("/") else { return nil }
        let components = (executablePath as NSString).pathComponents
        guard let index = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") && $0.count > 4 }) else {
            return nil
        }
        return NSString.path(withComponents: Array(components.prefix(through: index)))
    }

    static func cpuFraction(
        current: ProcessSampleReading,
        previous: ProcessSampleReading?,
        processorCount: Int,
        nanosecondsPerTick: Double
    ) -> Double? {
        guard let previous,
              previous.identity == current.identity,
              previous.path == current.path,
              current.sampledAt > previous.sampledAt,
              current.cpuTicks >= previous.cpuTicks,
              processorCount > 0,
              nanosecondsPerTick.isFinite,
              nanosecondsPerTick > 0
        else { return nil }
        let elapsed = Double(current.sampledAt - previous.sampledAt)
        let cpu = Double(current.cpuTicks - previous.cpuTicks) * nanosecondsPerTick
        return min(1, max(0, cpu / elapsed / Double(processorCount)))
    }

    static func group(
        readings: [ProcessSampleReading],
        previous: [String: ProcessSampleReading],
        processorCount: Int,
        nanosecondsPerTick: Double,
        metadata: (String) -> AppMetadata
    ) -> [ProcessUse] {
        var groups: [String: ProcessUse] = [:]
        for reading in readings {
            let cpu = cpuFraction(
                current: reading,
                previous: previous[reading.identity],
                processorCount: processorCount,
                nanosecondsPerTick: nanosecondsPerTick
            ) ?? 0
            let memory = max(0, reading.residentBytes)
            if let appPath = applicationPath(for: reading.path) {
                let key = "app:\(appPath)"
                if var group = groups[key] {
                    group.memoryBytes = group.memoryBytes.addingReportingOverflow(memory).overflow
                        ? Int64.max : group.memoryBytes + memory
                    group.cpu = min(1, group.cpu + cpu)
                    groups[key] = group
                } else {
                    let info = metadata(appPath)
                    let fallbackName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
                    let name = info.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
                    groups[key] = ProcessUse(
                        name: name,
                        bundleID: info.bundleID,
                        bundleURL: URL(fileURLWithPath: appPath),
                        memoryBytes: memory,
                        cpu: cpu
                    )
                }
            } else {
                let name = reading.name.isEmpty ? "PID \(reading.pid)" : reading.name
                let key = "proc:\(name)"
                if var group = groups[key] {
                    group.memoryBytes = group.memoryBytes.addingReportingOverflow(memory).overflow
                        ? Int64.max : group.memoryBytes + memory
                    group.cpu = min(1, group.cpu + cpu)
                    groups[key] = group
                } else {
                    groups[key] = ProcessUse(name: name, memoryBytes: memory, cpu: cpu)
                }
            }
        }
        return groups.values.sorted { lhs, rhs in
            if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
            if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }.prefix(maxTopProcesses).map { $0 }
    }
}

actor ProcessSampler {
    private var previous: [String: ProcessSampleReading] = [:]
    private var metadataCache: [String: AppMetadata] = [:]
    private let nanosecondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return 1 }
        return Double(timebase.numer) / Double(timebase.denom)
    }()

    func sample() -> [ProcessUse] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else {
            previous.removeAll()
            return []
        }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 256)
        let capacity = Int32(pids.count * MemoryLayout<Int32>.stride)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, capacity) }
        guard count > 0 else {
            previous.removeAll()
            return []
        }
        var readings: [ProcessSampleReading] = []
        readings.reserveCapacity(Int(count))
        for pid in pids.prefix(min(Int(count), pids.count)) where pid > 0 {
            if Task.isCancelled { break }
            var info = proc_taskallinfo()
            let size = Int32(MemoryLayout<proc_taskallinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else { continue }
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let bytes = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            let path = bytes > 0 ? String(cString: buffer) : ""
            let kernelName = withUnsafeBytes(of: info.pbsd.pbi_name) { raw in
                String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            let name = path.isEmpty
                ? (kernelName.isEmpty ? "PID \(pid)" : kernelName)
                : URL(fileURLWithPath: path).lastPathComponent
            readings.append(ProcessSampleReading(
                pid: pid,
                startSeconds: UInt64(info.pbsd.pbi_start_tvsec),
                startMicroseconds: UInt64(info.pbsd.pbi_start_tvusec),
                path: path,
                name: name,
                cpuTicks: info.ptinfo.pti_total_user &+ info.ptinfo.pti_total_system,
                residentBytes: Int64(clamping: info.ptinfo.pti_resident_size),
                sampledAt: DispatchTime.now().uptimeNanoseconds
            ))
        }
        let consumers = ProcessGrouping.group(
            readings: readings,
            previous: previous,
            processorCount: ProcessInfo.processInfo.activeProcessorCount,
            nanosecondsPerTick: nanosecondsPerTick,
            metadata: metadata(for:)
        )
        previous = Dictionary(uniqueKeysWithValues: readings.map { ($0.identity, $0) })
        return consumers
    }

    private func metadata(for path: String) -> AppMetadata {
        if let cached = metadataCache[path] { return cached }
        let url = URL(fileURLWithPath: path)
        let bundle = Bundle(url: url)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let info = AppMetadata(bundleID: bundle?.bundleIdentifier, displayName: name)
        metadataCache[path] = info
        return info
    }
}
