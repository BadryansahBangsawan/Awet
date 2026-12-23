import Foundation

/// The app a cache folder belongs to, read from where the folder sits.
struct CacheOwner: Equatable, Sendable {
    /// Folder names and bundle identifiers that can belong to the app.
    var names: [String]
    var displayName: String
    var bundleID: String?
    /// Known apps match exactly, so an open Xcode does not count as VS Code.
    var isExact = false
    /// Command line tools that write here too. They match exactly, and one of them open is enough to wait.
    var tools: [String] = []
    /// Only an app writes here, so nothing does while it is closed.
    var isApp: Bool { bundleID != nil && tools.isEmpty }
    /// Whether looking at what runs is enough to know that nobody writes here. Awet's own question to Homebrew
    /// writes into Homebrew's cache, so there the last write says nothing.
    var isKnownWhenClosed: Bool { isApp || tools == ["brew"] }

    static func of(path: String, home: URL) -> CacheOwner? {
        let prefix = home.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/").map(String.init)
        guard let first = parts.first else { return nil }
        if first == "Library", parts.count > 2, parts[1] != "pnpm" {
            return libraryOwner(Array(parts.dropFirst()), home: home)
        }
        // A finished session is guarded by its own check, not by the tool running.
        if AIToolCleanupCatalog.sessionSpec(for: path, home: home.path) != nil { return nil }
        if first == ".android" { return CacheOwner(names: ["qemu-system"], displayName: "emulator Android") }
        if first == ".gradle" { return known("Android Studio", "com.google.android.studio").writtenAlso(by: ["gradle"]) }
        if let store = PackageStore.at(path, home: home.path) { return CacheOwner(tool: store.tools, displayName: store.name) }
        if let tools = toolPlaces.first(where: { path == prefix + $0.key || path.hasPrefix(prefix + $0.key + "/") })?.value {
            return CacheOwner(tool: tools, displayName: tools[0])
        }
        guard toolFolders.contains(first) else { return nil }
        let tool = String(first.dropFirst())
        return CacheOwner(names: [tool, "cli \(tool)"], displayName: tool.capitalized)
    }

    /// A folder no app owns, only commands.
    private init(tool tools: [String], displayName: String) {
        self.init(names: [], displayName: displayName, isExact: true, tools: tools)
    }

    private init(names: [String], displayName: String, bundleID: String? = nil, isExact: Bool = false, tools: [String] = []) {
        self.names = names
        self.displayName = displayName
        self.bundleID = bundleID
        self.isExact = isExact
        self.tools = tools
    }

    private func writtenAlso(by tools: [String]) -> CacheOwner {
        var copy = self
        copy.tools = tools
        return copy
    }

    /// Stores of package tools that `ScanEngine` lists.
    private static let toolPlaces: [String: [String]] = [
        ".npm": ["npm"], ".pnpm-store": ["pnpm"], ".cache/pnpm": ["pnpm"], ".local/share/pnpm": ["pnpm"], "Library/pnpm": ["pnpm"],
        ".cache/yarn": ["yarn"], ".cache/pip": ["pip"],
    ]

    /// Folders in `~/Library/Caches` that commands fill, by their normalized name.
    private static let toolCaches: [String: [String]] = [
        "gobuild": ["go"], "homebrew": ["brew"], "cocoapods": ["pod"], "pip": ["pip"], "yarn": ["yarn"], "npm": ["npm"],
        "composer": ["composer"], "deno": ["deno"], "pypoetry": ["poetry"], "nodegyp": ["npm", "node"], "awetbuild": swift,
    ]
    private static let swift = ["swift", "clang", "xcodebuild"]

    private static let toolFolders: Set<String> = [
        ".claude", ".omp", ".codex", ".gemini", ".ollama", ".lmstudio", ".docker", ".orbstack",
    ]

    /// Folders that hold several apps of one maker.
    private static let makerFolders: Set<String> = ["Google", "Microsoft", "BraveSoftware"]

    static func isMakerFolder(_ name: String) -> Bool { makerFolders.contains(name) }

    private static let knownApps: [String: CacheOwner] = [
        "bravesoftware": known("Brave", "com.brave.Browser"),
        "bravebrowser": known("Brave", "com.brave.Browser"),
        "arc": known("Arc", "company.thebrowser.Browser"),
        "chrome": known("Google Chrome", "com.google.Chrome", also: "Chrome"),
        "microsoftedge": known("Microsoft Edge", "com.microsoft.edgemac"),
        "code": known("VS Code", "com.microsoft.VSCode", also: "Code"),
        "claude": known("Claude", "com.anthropic.claudefordesktop"),
        "orgswiftswiftpm": known("Xcode", "com.apple.dt.Xcode").writtenAlso(by: swift),
    ]

    private static func known(_ name: String, _ bundleID: String, also folder: String? = nil) -> CacheOwner {
        CacheOwner(names: [name, bundleID] + (folder.map { [$0] } ?? []), displayName: name, bundleID: bundleID, isExact: true)
    }

    private static func libraryOwner(_ parts: [String], home: URL) -> CacheOwner? {
        let name = parts[1]
        switch parts[0] {
        case "Developer":
            return known("Xcode", "com.apple.dt.Xcode").writtenAlso(by: swift)
        case "Containers", "Group Containers":
            let owner = ScanEngine.containerOwnerIdentifier(
                container: name,
                at: home.appendingPathComponent("Library/\(parts[0])").path,
                isGroupContainer: parts[0] == "Group Containers",
                fileManager: .default
            )
            let app = owner.hasPrefix("group.") ? String(owner.dropFirst("group.".count)) : owner
            return CacheOwner(names: [app], displayName: app, bundleID: app)
        case "Application Support":
            let isShared = isMakerFolder(name) && parts.count > 3
            return named(isShared ? parts[2] : name)
        case "Caches", "Logs", "HTTPStorages", "WebKit":
            return named(name)
        case "Saved Application State":
            return named((name as NSString).deletingPathExtension)
        default:
            return nil
        }
    }

    private static func named(_ name: String) -> CacheOwner {
        if let tools = toolCaches[RunningApps.normalized(name)] { return CacheOwner(tool: tools, displayName: name) }
        return knownApps[RunningApps.normalized(name)]
            ?? CacheOwner(names: [name], displayName: name, bundleID: name.contains(".") ? name : nil)
    }
}
