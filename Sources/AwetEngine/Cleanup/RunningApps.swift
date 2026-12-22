import AppKit
import Darwin
import Foundation

/// The apps and coding tools that are open right now.
struct RunningApps: Sendable {
    private let identifiers: Set<String>

    init(_ identifiers: Set<String>) {
        self.identifiers = Set(identifiers.map(Self.normalized)).subtracting([""])
    }

    /// Folder, app and bundle names spell one app differently:
    /// "Brave-Browser", "Brave Browser", "com.brave.Browser".
    static func normalized(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    func contains(_ owner: CacheOwner) -> Bool {
        owner.names.map(Self.normalized).contains { name in
            if identifiers.contains(name) { return true }
            guard !owner.isExact, name.count >= 4 else { return false }
            // The second half covers helpers: "com.app.helper" of "com.app".
            return identifiers.contains { $0.contains(name) || ($0.count >= 8 && name.hasPrefix($0)) }
        }
    }

    /// Why this path has to wait, or nil when nothing that owns it is open.
    func reasonToWait(for found: FoundItem, home: URL) -> String? {
        // Attachments are copies of the user's own; Mail does not need them back.
        guard found.kind != .mail else { return nil }
        for path in found.item.paths {
            if let owner = CacheOwner.of(path: path.path, home: home), contains(owner) {
                return CleanRefusal.appIsOpen(Self.name(of: owner)).text
            }
        }
        return nil
    }

    /// A bundle identifier means nothing to the user; the app's own name does.
    private static func name(of owner: CacheOwner) -> String {
        guard owner.displayName == owner.bundleID,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner.displayName) else {
            return owner.displayName
        }
        return app.deletingPathExtension().lastPathComponent
    }

    // MARK: - Reading the system

    static func currentIdentifiers() -> Set<String> {
        var values = commandLineTools()
        for app in NSWorkspace.shared.runningApplications {
            if let bundleID = app.bundleIdentifier { values.insert(bundleID) }
            if let name = app.localizedName { values.insert(name) }
        }
        return values
    }

    /// Coding tools and the Android emulator run without an app of their own.
    /// Prefixed, so the Claude tool in a terminal is not taken for the Claude app.
    private static func commandLineTools() -> Set<String> {
        let tools: Set<String> = ["claude", "omp", "codex", "ollama"]
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var found: Set<String> = []
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(count)) where proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
            let name = String(cString: buffer)
            if tools.contains(name) { found.insert("cli \(name)") }
            if name == "omp" { found.insert("omp") }
            if name.hasPrefix("qemu-system") { found.insert("qemu-system") }
        }
        return found
    }
}
