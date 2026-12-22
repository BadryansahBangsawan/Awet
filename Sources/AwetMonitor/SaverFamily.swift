import Foundation

/// Which processes belong to an app, and which apps the saver may never touch.
enum SaverFamily {
    static func isForbidden(bundleID: String, path: String) -> Bool {
        let id = bundleID.lowercased()
        let system = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
                      "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.windowmanager"]
        return id.hasPrefix("com.awet.") || system.contains(id) || isSystem(path: path)
    }

    static func isSystem(path: String) -> Bool {
        path.hasPrefix("/System/Library/CoreServices/") || path.hasPrefix("/usr/libexec/") || path.hasPrefix("/usr/sbin/")
    }

    /// The app, what lives in its bundle, what it is responsible for, and everything those started.
    /// Stops at `others`: an app that was started by this one is still an app of its own.
    static func members(
        bundlePath: String, mainPID: Int32?, others: [SaverRunningApp], in processes: [SaverProcess]
    ) -> Set<Int32> {
        let prefix = bundlePath.isEmpty ? nil : bundlePath + "/"
        let walls = others.filter { $0.path != bundlePath }
        // A bundle that holds this app does not wall it off.
        let wallPaths = walls.map { $0.path + "/" }.filter { !(bundlePath + "/").hasPrefix($0) }
        let wallPIDs = Set(walls.map(\.pid)).subtracting(mainPID.map { [$0] } ?? [])
        func isWalled(_ process: SaverProcess) -> Bool {
            wallPIDs.contains(process.pid) || wallPaths.contains { process.path.hasPrefix($0) }
        }
        let roots = processes.filter { process in
            !isWalled(process)
                && (process.pid == mainPID || (mainPID != nil && process.responsible == mainPID)
                    || prefix.map { process.path.hasPrefix($0) } == true)
        }
        return withDescendants(Set(roots.map(\.pid)), in: processes, skipping: isWalled)
    }

    static func withDescendants(
        _ roots: Set<Int32>, in processes: [SaverProcess], skipping: (SaverProcess) -> Bool = { _ in false }
    ) -> Set<Int32> {
        let children = Dictionary(grouping: processes, by: \.parent)
        var found = roots
        var queue = Array(roots)
        while let pid = queue.popLast() {
            for child in children[pid] ?? [] where !found.contains(child.pid) && !skipping(child) {
                found.insert(child.pid)
                queue.append(child.pid)
            }
        }
        return found
    }
}
