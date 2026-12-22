import Darwin
import Foundation

/// Bytes written by every process this user may ask about. Root processes refuse without the helper.
actor ProcessReader: ProcessSource {
    private struct Key: Hashable {
        var pid: Int32
        var start: UInt64
    }
    private var owners: [Key: AppOwner] = [:]

    func sample() async -> ProcessTable {
        let takenAt = mach_absolute_time()
        var pids = [pid_t](repeating: 0, count: max(0, Int(proc_listallpids(nil, 0))) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var seen: [Key: AppOwner] = [:]
        var samples: [ProcessSample] = []
        for pid in pids.prefix(max(0, Int(count))) where pid > 0 {
            var info = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard status == 0 else { continue }
            let key = Key(pid: pid, start: info.ri_proc_start_abstime)
            guard let owner = owners[key] ?? ProcessOwner.of(pid) else { continue }
            seen[key] = owner
            samples.append(ProcessSample(
                pid: pid, start: key.start, written: Int64(min(info.ri_diskio_byteswritten, UInt64(Int64.max))), owner: owner))
        }
        owners = seen
        return ProcessTable(takenAt: takenAt, processes: samples)
    }
}

/// Which app a process works for: its own bundle, else the bundle of the process macOS holds responsible
/// for it (that is how WebKit's helpers count with Safari), else the tool's own name.
enum ProcessOwner {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The outermost `.app` in a path: a helper app inside an app belongs to the outer one.
    static func bundlePath(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    static func of(_ pid: pid_t) -> AppOwner? {
        guard let own = path(pid) else { return nil }
        let parent = responsible.map { $0(pid) }.flatMap { $0 > 0 && $0 != pid ? path($0) : nil }
        return owner(path: own, responsiblePath: parent)
    }

    static func owner(path: String, responsiblePath: String?) -> AppOwner {
        if let bundle = bundlePath(path) ?? responsiblePath.flatMap(bundlePath) {
            let url = URL(fileURLWithPath: bundle)
            let info = Bundle(url: url)
            let name = info?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? info?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return AppOwner(id: bundle, name: name, bundleID: info?.bundleIdentifier, bundleURL: url)
        }
        let name = (path as NSString).lastPathComponent
        return AppOwner(id: "bin:\(name)", name: name)
    }
}
