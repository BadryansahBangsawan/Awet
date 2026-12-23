import AppKit
import Darwin

/// The app a session runs in: Terminal, iTerm, Ghostty, VS Code and so on. Found by walking up from its process.
struct SessionApp {
    var parent: @MainActor (Int32) -> Int32?
    /// Brings a normal app to the front. False when this process is none, or is Awet itself.
    var show: @MainActor (Int32) -> Bool

    /// Deep enough for shells inside shells, and an end when the table changes underneath.
    private static let deepest = 40

    @MainActor
    func bringForward(from process: Int32) -> Bool {
        var pid = process
        for _ in 0..<Self.deepest {
            guard pid > 1 else { return false }
            if show(pid) { return true }
            guard let next = parent(pid), next != pid else { return false }
            pid = next
        }
        return false
    }

    static let mac = SessionApp(parent: { parent(of: $0) }, show: { show($0) })

    private static func parent(of pid: Int32) -> Int32? {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    @MainActor
    private static func show(_ pid: Int32) -> Bool {
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return false }
        app.unhide()
        // macOS may ignore `activate` from an app that is not in front, and the island never is. Opening a running app always works.
        guard let url = app.bundleURL else { return app.activate() }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return true
    }
}
