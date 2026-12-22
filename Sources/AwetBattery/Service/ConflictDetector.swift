import Darwin
import Foundation

/// Finds other programs that are driving charging right now. An installed but closed app is not a conflict.
package enum ConflictDetector {
    private static let programs: [(name: String, marks: [String])] = [
        ("BatFi", ["/BatFi.app/Contents/MacOS/BatFi"]),
        ("AlDente", ["/AlDente.app/Contents/MacOS/AlDente", "/com.apphousekitchen.aldente-pro.helper", "/com.davidwernhart.Helper"]),
        ("batt", ["/bin/batt", "/batt.app/Contents/MacOS/batt"]),
        ("Battery Toolkit", ["/me.mhaeuser.batterytoolkitd", "/Battery Toolkit.app/Contents/MacOS/Battery Toolkit"]),
    ]

    package static func live() -> [String] {
        active(paths: runningPrograms(), appleLimit: MacOSChargePolicy.current())
    }

    static func active(paths: [String], appleLimit: Int?) -> [String] {
        var found = programs.filter { program in
            paths.contains { path in program.marks.contains { path.hasSuffix($0) } }
        }.map(\.name)
        if let appleLimit, appleLimit < 100 { found.append("macOS") }
        return found
    }

    private static func runningPrograms() -> [String] {
        let room = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: room)
        let count = Int(proc_listallpids(&pids, Int32(room * MemoryLayout<pid_t>.stride)))
        return pids.prefix(max(0, count)).compactMap { pid in
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : nil
        }
    }
}

/// The charge level macOS itself asks for. powerd keeps it in a file anyone may read.
package enum MacOSChargePolicy {
    package static func current() -> Int? {
        (try? Data(contentsOf: URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist"))).flatMap(limit)
    }

    /// 100 means macOS wants a full charge for its own calibration.
    static func limit(in data: Data) -> Int? {
        func dictionary(_ data: Data) -> [String: Any]? {
            (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
        guard let policies = dictionary(data)?["policies"] as? Data,
              let objects = dictionary(policies)?["$objects"] as? [Any] else { return nil }
        return objects.lazy.compactMap { ($0 as? [String: Any])?["soclimit"] as? Int }.first
    }
}
