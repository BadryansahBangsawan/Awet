import Foundation
import AwetCore

/// Finds the installed tools in their usual folders before walking PATH. Pure filesystem checks:
/// no shell is started, so a slow shell profile never delays the screen.
struct ToolLocator: Sendable {
    var homeDirectory: URL
    var pathDirectories: [String]
    var systemFolders: [URL]
    var isExecutable: @Sendable (String) -> Bool

    static let defaultSystemFolders = [
        URL(fileURLWithPath: "/opt/homebrew/bin"),
        URL(fileURLWithPath: "/usr/local/bin"),
    ]

    init(
        homeDirectory: URL,
        pathVariable: String?,
        systemFolders: [URL] = ToolLocator.defaultSystemFolders,
        isExecutable: @escaping @Sendable (String) -> Bool = { ToolLocator.fileIsExecutable($0) }
    ) {
        self.homeDirectory = homeDirectory
        self.pathDirectories = (pathVariable ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        self.systemFolders = systemFolders
        self.isExecutable = isExecutable
    }

    static func fileIsExecutable(_ path: String) -> Bool {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    func locate(_ tool: AgentTool) -> URL? {
        let name = tool == .claudeCode ? "claude" : "codex"
        for folder in folders() {
            if let found = binary(named: name, in: folder) { return found }
        }
        return nil
    }

    private func folders() -> [URL] {
        var list: [URL] = [
            homeDirectory.appendingPathComponent(".local/bin"),
            homeDirectory.appendingPathComponent(".local/share/claude/versions"),
            homeDirectory.appendingPathComponent(".bun/bin"),
            homeDirectory.appendingPathComponent(".cargo/bin"),
        ]
        list.append(contentsOf: systemFolders)
        list.append(contentsOf: pathDirectories.map { URL(fileURLWithPath: $0) })
        return list
    }

    private func binary(named name: String, in folder: URL) -> URL? {
        if name == "claude",
           folder.lastPathComponent == "versions",
           folder.deletingLastPathComponent().lastPathComponent == "claude" {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
            return entries
                .filter { isExecutable($0.path) }
                .sorted { Self.isNewer($0.lastPathComponent, $1.lastPathComponent) }
                .first
        }
        let candidate = folder.appendingPathComponent(name)
        return isExecutable(candidate.path) ? candidate : nil
    }

    private static func isNewer(_ left: String, _ right: String) -> Bool {
        let a = left.split(separator: ".").map { Int($0) ?? 0 }
        let b = right.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return left > right
    }
}
