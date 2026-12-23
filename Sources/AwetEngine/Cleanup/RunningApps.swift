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
        openTool(of: owner) != nil || containsApp(of: owner)
    }

    private func openTool(of owner: CacheOwner) -> String? {
        owner.tools.first { identifiers.contains(Self.normalized("cli \($0)")) }
    }

    private func containsApp(of owner: CacheOwner) -> Bool {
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
                return CleanRefusal.appIsOpen(openTool(of: owner) ?? Self.name(of: owner)).text
            }
        }
        return nil
    }

    /// A bundle identifier means nothing to the user; the app's own name does.
    private static func name(of owner: CacheOwner) -> String {
        guard owner.displayName == owner.bundleID else { return owner.displayName }
        return installed(owner.bundleID, called: owner.displayName)?.name ?? owner.displayName
    }

    /// The app on this Mac with this identifier, or else the one with this name in the Applications folder.
    static func installed(_ bundleID: String?, called name: String) -> (name: String, bundleID: String)? {
        let url = bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            ?? URL(fileURLWithPath: "/Applications/\(name).app")
        guard let found = Bundle(url: url)?.bundleIdentifier,
              // As it is written on the disk: `discord` is `Discord.app`.
              let file = try? url.resourceValues(forKeys: [.nameKey]).name else { return nil }
        return ((file as NSString).deletingPathExtension, found)
    }

    // MARK: - Reading the system

    @MainActor static func currentIdentifiers() async -> Set<String> {
        // Reading a command line can wait for memory that was swapped out.
        var values = await runDetached { commandLineTools() }
        for app in NSWorkspace.shared.runningApplications {
            if let bundleID = app.bundleIdentifier { values.insert(bundleID) }
            if let name = app.localizedName { values.insert(name) }
        }
        return values
    }

    /// Coding tools, build tools and the Android emulator run without an app of their own.
    private static func commandLineTools() -> Set<String> {
        Set(RunningProcess.all(argumentsOf: isInterpreter).compactMap { tool(atPath: $0.path, arguments: $0.arguments) })
    }

    /// The program of every process.
    static func executables() -> [String] {
        RunningProcess.all(argumentsOf: { _ in false }).map(\.path).filter { !$0.isEmpty }
    }

    /// Programs that are the tool themselves, by file name.
    private static let programs: [String: String] = [
        "claude": "claude", "omp": "omp", "codex": "codex", "ollama": "ollama", "swift": "swift", "swiftc": "swift",
        "swift-build": "swift", "swift-package": "swift", "swift-test": "swift", "swift-run": "swift", "swift-frontend": "swift",
        "swift-driver": "swift", "clang": "clang", "clang++": "clang", "xcodebuild": "xcodebuild", "cargo": "cargo", "rustc": "cargo",
        "node": "node", "bun": "bun", "bunx": "bun", "deno": "deno", "pnpm": "pnpm", "go": "go", "uv": "uv", "uvx": "uv",
        "gradle": "gradle", "brew": "brew", "pod": "pod", "dart": "dart", "dotnet": "dotnet", "composer": "composer",
        "java": "java", "gem": "gem", "bundle": "gem", "poetry": "poetry", "pre-commit": "pre-commit", "gh": "gh",
    ]

    /// Programs that run somebody else's script: what they run says which tool it is.
    private static let interpreters = ["node", "bun", "ruby", "python", "java", "php", "bash", "sh", "zsh"]

    private static func isInterpreter(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return interpreters.contains { name.hasPrefix($0) }
    }

    /// Scripts and main classes, by file name without its ending.
    private static let scripts: [String: String] = [
        "npm-cli": "npm", "npx-cli": "npm", "npm": "npm", "npx": "npm", "pnpm": "pnpm", "pnpx": "pnpm", "yarn": "yarn", "yarnpkg": "yarn",
        "pod": "pod", "brew": "brew", "gem": "gem", "bundle": "gem", "bundler": "gem", "pip": "pip", "pip3": "pip", "poetry": "poetry",
        "composer": "composer", "gradlew": "gradle", "gradle": "gradle", "GradleWrapperMain": "gradle", "GradleDaemon": "gradle",
        "pre-commit": "pre-commit", "mvn": "mvn", "Launcher": "mvn",
    ]

    /// Prefixed, so the Claude tool in a terminal is not taken for the Claude app.
    static func tool(atPath path: String, arguments: [String] = []) -> String? {
        // Claude's program is named after its version.
        if path.contains("/claude/versions/") { return "cli claude" }
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix("qemu-system") { return "qemu-system" }
        if isInterpreter(path) {
            let started = arguments.dropFirst().lazy.compactMap { word -> String? in
                let file = (word as NSString).lastPathComponent
                // `npm-cli.js`, and the last part of `org.gradle.launcher.daemon.bootstrap.GradleDaemon`.
                return scripts[file] ?? scripts[(file as NSString).deletingPathExtension] ?? scripts[(file as NSString).pathExtension]
            }
            if let script = started.first { return "cli \(script)" }
        }
        return programs[name].map { "cli \($0)" }
    }
}
