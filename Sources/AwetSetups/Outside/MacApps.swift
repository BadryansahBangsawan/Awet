import AppKit
import AwetCore
import UniformTypeIdentifiers

struct MacApps: AppControl {
    @MainActor func running() async -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, let id = app.bundleIdentifier else { return nil }
            return RunningApp(
                pid: app.processIdentifier, app: AppReference(bundleID: id, name: app.localizedName ?? id, path: app.bundleURL?.path),
                hasDockIcon: app.activationPolicy == .regular)
        }
    }

    func locate(_ app: AppReference) async -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID), isInstalled(url) { return url }
        guard let path = app.path, let found = Bundle(path: path)?.bundleIdentifier, found.lowercased() == app.bundleID.lowercased() else { return nil }
        let url = URL(fileURLWithPath: path)
        return isInstalled(url) ? url : nil
    }
    /// macOS still knows apps that lie in the Trash.
    private func isInstalled(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) && !url.pathComponents.contains(".Trash") && !url.pathComponents.contains(".Trashes")
    }

    func describe(_ url: URL) async -> AppReference? {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return AppReference(bundleID: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: url.path)
    }

    func defaultApp(for kind: DefaultApp) async -> URL? {
        switch kind {
        case .web: return URL(string: "https://example.com").flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
        case .file(let url): return NSWorkspace.shared.urlForApplication(toOpen: url)
        case .terminal:
            // The app that opens .command files is what macOS treats as the default terminal.
            return UTType("com.apple.terminal.shell-script").flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        }
    }

    func launch(_ app: URL) async throws -> Int32 {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration).processIdentifier
    }

    @MainActor func isReady(_ pid: Int32) async -> Bool { NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching ?? false }
    func isRunning(_ pid: Int32) async -> Bool { kill(pid, 0) == 0 || errno == EPERM }
    @MainActor func bringForward(_ pid: Int32) async {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.unhide()
        // Awet may be in front; macOS lets the front app hand over.
        if NSApp?.isActive == true { NSApp.yieldActivation(to: app) }
        app.activate()
    }
    @MainActor func quit(_ pid: Int32) async { NSRunningApplication(processIdentifier: pid)?.terminate() }

    func open(_ items: [URL], with app: URL?) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        if let app {
            _ = try await NSWorkspace.shared.open(items, withApplicationAt: app, configuration: configuration)
        } else {
            for item in items { _ = try await NSWorkspace.shared.open(item, configuration: configuration) }
        }
    }

    func run(script: URL, in terminal: URL) async throws -> Bool {
        if Self.runsShells(terminal, script: script) {
            try await open([script], with: terminal)
            return true
        }
        guard let arguments = Self.arguments(for: Bundle(url: terminal)?.bundleIdentifier ?? "", script: script.path) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        configuration.arguments = arguments
        // A running app never sees new arguments.
        configuration.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(at: terminal, configuration: configuration)
        return true
    }

    /// Editors open script files too, but only to show them. The Shell role means the app runs them.
    private static func runsShells(_ app: URL, script: URL) -> Bool {
        var accepts = DarwinBoolean(false)
        return LSCanURLAcceptURL(script as CFURL, app as CFURL, .shell, [], &accepts) == noErr && accepts.boolValue
    }
    func isTerminal(_ app: AppReference) async -> Bool {
        guard let url = await locate(app) else { return false }
        // macOS answers only for a file that exists. This one is empty.
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent("awet-sample.command")
        if !FileManager.default.fileExists(atPath: sample.path) { try? Data().write(to: sample) }
        return Self.runsShells(url, script: sample)
    }

    /// Terminals that open no documents but take a program to run. Passed as separate arguments, never as one line.
    static func arguments(for bundleID: String, script: String) -> [String]? {
        switch bundleID.lowercased() {
        case "org.alacritty", "io.alacritty", "com.mitchellh.ghostty", "com.raphaelamorim.rio": ["-e", script]
        case "net.kovidgoyal.kitty": [script]
        case "com.github.wez.wezterm": ["start", "--", script]
        default: nil
        }
    }
}

struct MacFiles: FileLooking {
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    func isFolder(_ path: String) -> Bool {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let values = try? real.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }
    func diskNames() -> Set<String> {
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        return Set(mounted.filter { $0.path.hasPrefix("/Volumes/") }.map(\.lastPathComponent))
    }
}

extension Outside {
    static func mac(home: String) -> Outside {
        Outside(
            apps: MacApps(), files: MacFiles(), pages: BrowserScript(), windows: AccessibilityWindows(), survey: MacSurvey(),
            processes: ProcessTable(), clock: SystemClock(), home: home, ownBundleID: Bundle.main.bundleIdentifier ?? "com.awet.app")
    }
}
