import Darwin
import Foundation

struct ProcessEntry: Sendable, Equatable {
    var pid: Int32
    var parent: Int32
    /// Process group: the parts of one pipeline share it.
    var group: Int32
    var user: UInt32
    /// The controlling terminal, nil for a process without one.
    var terminal: Int32? = nil
    var name: String
    /// nil when macOS does not let us read it, as for processes of another user.
    var arguments: [String]? = nil
    var path: String? = nil
}

protocol ProcessListing: Sendable {
    /// nil when the list cannot be read.
    func processes() async -> [ProcessEntry]?
}

struct ProcessTable: ProcessListing {
    func processes() async -> [ProcessEntry]? {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var bytes = 0
        guard sysctl(&query, 4, nil, &bytes, nil, 0) == 0, bytes > 0 else { return nil }
        // Room for processes that start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: bytes / MemoryLayout<kinfo_proc>.stride + 64)
        bytes = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &list, &bytes, nil, 0) == 0 else { return nil }
        return list.prefix(bytes / MemoryLayout<kinfo_proc>.stride).compactMap { info in
            let pid = info.kp_proc.p_pid
            guard pid > 0, info.kp_proc.p_stat != CChar(SZOMB) else { return nil }
            let device = info.kp_eproc.e_tdev
            let name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return ProcessEntry(
                pid: pid, parent: info.kp_eproc.e_ppid, group: info.kp_eproc.e_pgid, user: info.kp_eproc.e_ucred.cr_uid,
                terminal: device == -1 ? nil : device, name: name, arguments: Self.arguments(of: pid), path: Self.path(of: pid))
        }
    }

    static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    static func arguments(of pid: Int32) -> [String]? {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        // Layout: count, path of the program, padding zeros, then the arguments.
        var rest = buffer[MemoryLayout<Int32>.size..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var found: [String] = []
        while found.count < count, !rest.isEmpty {
            found.append(String(decoding: rest.prefix { $0 != 0 }, as: UTF8.self))
            rest = rest.drop { $0 != 0 }.dropFirst()
        }
        return found.count == count ? found : nil
    }
}
