import AppKit

/// Whether an app runs, and a polite way to ask it to quit.
enum RunningAppGuard {
    /// Asks every running instance to quit the normal way (like Cmd-Q), never
    /// force-terminating. The app may still refuse (e.g. an unsaved-changes
    /// prompt), so check `systemIsRunning` again before removing.
    static func requestQuit(bundleIdentifier: String, appURL: URL?) {
        for app in runningInstances(bundleIdentifier: bundleIdentifier, appURL: appURL) {
            app.terminate()
        }
    }

    static func systemIsRunning(bundleIdentifier: String, appURL: URL?) -> Bool {
        !runningInstances(bundleIdentifier: bundleIdentifier, appURL: appURL).isEmpty
    }

    /// Matches on bundle identifier, or on bundle location for apps whose
    /// identifier is a fallback name.
    private static func runningInstances(bundleIdentifier: String, appURL: URL?) -> [NSRunningApplication] {
        let appPath = appURL?.standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.filter { running in
            if running.bundleIdentifier == bundleIdentifier { return true }
            guard let appPath, let runningPath = running.bundleURL?.standardizedFileURL.path else { return false }
            return runningPath == appPath
        }
    }
}
