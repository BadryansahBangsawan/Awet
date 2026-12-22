import Foundation

/// Whether Awet.app is still on this Mac.
package enum AppPresence: Equatable, Sendable {
    case present, missing
    /// Its disk is not mounted, or macOS did not let us look. Never a reason to give up the limit.
    case unknown

    /// The `.app` folder a program runs from. nil for a program outside an app.
    package static func bundle(ofProgram path: String) -> String? {
        path.range(of: ".app/Contents/MacOS/", options: .backwards).map { String(path[..<$0.lowerBound]) + ".app" }
    }

    /// False for the temporary place macOS runs a freshly downloaded app from: it is gone after every quit.
    package static func isLasting(_ path: String) -> Bool { !path.contains("/AppTranslocation/") }

    package static func look(at path: String) -> AppPresence { look(at: path, volumes: "/Volumes") }

    static func look(at path: String, volumes: String) -> AppPresence {
        if path.contains("/.Trash/") || path.contains("/.Trashes/") { return .missing }
        var info = stat()
        if stat(path, &info) == 0 { return .present }
        guard errno == ENOENT || errno == ENOTDIR else { return .unknown }
        guard path.hasPrefix(volumes + "/") else { return .missing }
        // An unmounted disk leaves nothing, or an empty folder that belongs to the disk around it.
        let name = path.dropFirst(volumes.count + 1).prefix { $0 != "/" }
        var disk = stat(), around = stat()
        guard stat("\(volumes)/\(name)", &disk) == 0, stat(volumes, &around) == 0 else { return .unknown }
        return disk.st_dev == around.st_dev ? .unknown : .missing
    }
}
