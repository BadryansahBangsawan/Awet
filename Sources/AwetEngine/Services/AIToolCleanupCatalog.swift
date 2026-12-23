import AwetCore
import Foundation

/// Every path the "AI tools" category may offer and remove.
///
/// The scanner builds items from this list, and the cleaner re-derives the
/// entry from an item's path immediately before removal. Only an exact path in
/// `specs(home:)` or an exact session shape
/// (`<root>/<project>/<uuid>.jsonl`, `<root>/<project>/<uuid>/`,
/// `<root>/<project>/<timestamp>_<uuid>.jsonl`, …) is accepted — never a glob
/// or a bare directory that merely sits under `~/.claude` or `~/.omp`.
///
/// Everything that is the user's work or configuration — `memory/`, skills,
/// plugins, hooks, extensions, settings, credentials, databases — is refused
/// by `isNeverTouch(_:)` before allow-list matching, so a future target edit
/// cannot quietly start deleting it.
enum AIToolCleanupCatalog {
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    /// A transcript modified this recently is treated as still open and is not
    /// offered for removal.
    static let openSessionWindow: TimeInterval = 10 * 60

    enum AITool: String, CaseIterable {
        case claudeDesktop, claudeCode, omp, chatGPT, cursor, windsurf, vscode, codex, gemini, ollama, lmStudio

        /// Rail/detail grouping order: desktop apps, coding agents, local models.
        var order: Int {
            switch self {
            case .claudeDesktop: return 0
            case .claudeCode: return 1
            case .omp: return 2
            case .chatGPT: return 3
            case .cursor: return 4
            case .windsurf: return 5
            case .vscode: return 6
            case .codex: return 7
            case .gemini: return 8
            case .ollama: return 9
            case .lmStudio: return 10
            }
        }
    }

    struct Spec: Hashable {
        let path: String
        let name: String
        let tool: AITool
        /// Opt-in items (session/chat history, the Claude VM image) are never
        /// pre-selected and are moved to the Trash, not unlinked.
        let isOptIn: Bool
        let note: String?
        /// Bundle identifier of the app that must not be running while this
        /// path is removed.
        let requiresQuitBundleID: String?
        let companionPaths: [String]
    }

    struct SessionLocation {
        let root: String
        let tool: AITool
        let note: String
        /// omp transcripts are named `<timestamp>_<uuid>.jsonl`; Claude Code
        /// uses a bare UUID.
        let hasTimestampPrefix: Bool
    }

    // MARK: - Targets

    /// Absolute, exact paths for caches and logs (pre-selected) and for the
    /// opt-in history files. Existing-ness is checked by the scanner.
    static func specs(home: String) -> [Spec] {
        var specs: [Spec] = []

        func add(
            _ relativePath: String,
            _ name: String,
            tool: AITool,
            isOptIn: Bool = false,
            note: String? = nil,
            requiresQuit: Bool = false
        ) {
            specs.append(Spec(
                path: "\(home)/\(relativePath)",
                name: name,
                tool: tool,
                isOptIn: isOptIn,
                note: note,
                requiresQuitBundleID: requiresQuit ? claudeBundleID : nil,
                companionPaths: []
            ))
        }

        let claudeDesktop = "Library/Application Support/Claude"
        add("\(claudeDesktop)/Cache", t("Cache Claude Desktop"), tool: .claudeDesktop)
        add("\(claudeDesktop)/Code Cache", t("Cache kode Claude Desktop"), tool: .claudeDesktop)
        add("\(claudeDesktop)/GPUCache", t("Cache GPU Claude Desktop"), tool: .claudeDesktop)
        add("\(claudeDesktop)/DawnWebGPUCache", t("Cache Dawn WebGPU Claude Desktop"), tool: .claudeDesktop)
        add("\(claudeDesktop)/DawnGraphiteCache", t("Cache Dawn Graphite Claude Desktop"), tool: .claudeDesktop)
        add("\(claudeDesktop)/GraphiteDawnCache", t("Cache Graphite Dawn Claude Desktop"), tool: .claudeDesktop)
        // Only the system of the virtual machine is a download. `sessiondata.img`, `machineIdentifier` and the
        // addresses beside it belong to the user and are never listed.
        for (file, name) in [("rootfs.img", t("Sistem Cowork Claude")), ("rootfs.img.zst", t("Unduhan sistem Cowork Claude"))] {
            add(
                "\(claudeDesktop)/vm_bundles/claudevm.bundle/\(file)",
                name,
                tool: .claudeDesktop,
                isOptIn: true,
                note: t("Claude download lagi pas Cowork dipakai. Tutup Claude dulu."),
                requiresQuit: true
            )
        }
        add("Library/Logs/Claude", t("Log Claude"), tool: .claudeDesktop)
        add(
            "Library/Caches/com.anthropic.claudefordesktop",
            t("Cache web Claude Desktop"),
            tool: .claudeDesktop
        )

        add(
            "Library/Caches/claude-cli-nodejs",
            t("Cache CLI Claude Code"),
            tool: .claudeCode
        )
        add(".claude/shell-snapshots", t("Snapshot shell Claude Code"), tool: .claudeCode)
        add(".claude/paste-cache", t("Cache tempelan Claude Code"), tool: .claudeCode)
        add(".claude/telemetry", t("Telemetri Claude Code"), tool: .claudeCode)
        add(".claude/cache", t("Cache Claude Code"), tool: .claudeCode)
        add(".claude/debug", t("Log debug Claude Code"), tool: .claudeCode)
        add(
            ".claude/file-history",
            t("Riwayat rewind Claude Code (opsional)"),
            tool: .claudeCode,
            isOptIn: true,
            note: t("Data buat mundur ke versi sebelumnya, nggak dicentang otomatis")
        )
        add(
            ".claude/history.jsonl",
            t("Riwayat prompt Claude Code (opsional)"),
            tool: .claudeCode,
            isOptIn: true,
            note: t("Riwayat prompt, nggak dicentang otomatis")
        )

        add(".omp/logs", t("Log omp"), tool: .omp)

        add("Library/Caches/com.openai.chat", t("Cache ChatGPT"), tool: .chatGPT)

        // Editors in the VS Code family share the same regenerable cache
        // folder names. Only the ones that exist become items.
        let editors: [(name: String, tool: AITool, root: String)] = [
            ("Cursor", .cursor, "Library/Application Support/Cursor"),
            ("Windsurf", .windsurf, "Library/Application Support/Windsurf"),
            ("VS Code", .vscode, "Library/Application Support/Code"),
        ]
        let editorCaches: [(folder: String, name: (String) -> String)] = [
            ("Cache", { t("Cache %@", $0) }),
            ("CachedData", { t("Data cache %@", $0) }),
            ("Code Cache", { t("Cache kode %@", $0) }),
            ("GPUCache", { t("Cache GPU %@", $0) }),
            ("logs", { t("Log %@", $0) }),
        ]
        for editor in editors {
            for cache in editorCaches {
                add(
                    "\(editor.root)/\(cache.folder)",
                    cache.name(editor.name),
                    tool: editor.tool
                )
            }
        }

        add(".codex/log", t("Log Codex"), tool: .codex)
        add(
            ".codex/sessions",
            t("Sesi Codex (opsional)"),
            tool: .codex,
            isOptIn: true,
            note: t("Riwayat sesi, nggak dicentang otomatis")
        )
        // Despite "tmp" in the name, Gemini CLI keeps active chat
        // transcripts, `/chat save` checkpoints and logs.json under
        // `~/.gemini/tmp/<hash>/`, so the row is history, not cache.
        add(
            ".gemini/tmp",
            t("File sementara Gemini CLI"),
            tool: .gemini,
            isOptIn: true,
            note: t("Isinya transkrip chat dan simpanan /chat save, nggak dicentang otomatis")
        )

        // Ollama and LM Studio keep the targets and names they had before this
        // category grew, so existing cleanup history and exclusions still map.
        add(".ollama/logs", t("Log Ollama"), tool: .ollama)
        add("Library/Caches/ollama", t("Cache Ollama"), tool: .ollama)
        add("Library/Caches/com.electron.ollama", t("Cache Electron Ollama"), tool: .ollama)
        add("Library/WebKit/com.electron.ollama", t("Data WebKit Ollama"), tool: .ollama)
        add(
            "Library/Saved Application State/com.electron.ollama.savedState",
            t("Jendela tersimpan Ollama"),
            tool: .ollama
        )
        add(
            ".ollama/history",
            t("Riwayat prompt CLI Ollama (opsional)"),
            tool: .ollama,
            isOptIn: true,
            note: t("Riwayat prompt, nggak dicentang otomatis")
        )
        add(".lmstudio/server-logs", t("Log server LM Studio"), tool: .lmStudio)
        add(
            ".lmstudio/conversations",
            t("Percakapan LM Studio (opsional)"),
            tool: .lmStudio,
            isOptIn: true,
            note: t("Riwayat chat, nggak dicentang otomatis")
        )

        return specs
    }

    // MARK: - Sessions

    static func sessionLocations(home: String) -> [SessionLocation] {
        [
            SessionLocation(
                root: "\(home)/.claude/projects",
                tool: .claudeCode,
                note: t("Riwayat sesi, nggak dicentang otomatis"),
                hasTimestampPrefix: false
            ),
            SessionLocation(
                root: "\(home)/.omp/agent/sessions",
                tool: .omp,
                note: t("Riwayat sesi, nggak dicentang otomatis"),
                hasTimestampPrefix: true
            ),
        ]
    }

    /// The companion of a transcript: `<uuid>.jsonl` ⇄ `<uuid>/`.
    static func sessionCompanions(for path: String) -> [String] {
        if path.hasSuffix(".jsonl") {
            return [String(path.dropLast(".jsonl".count))]
        }
        return [path + ".jsonl"]
    }

    /// The project folder a session lives in, or nil when the path is not
    /// exactly `<root>/<project>/<file>` with a sane project name.
    static func sessionProject(for path: String, location: SessionLocation) -> String? {
        let prefix = location.root + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = path.dropFirst(prefix.count)
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let project = String(parts[0])
        guard !project.isEmpty,
              project != "memory",
              !project.hasPrefix("."),
              !project.contains(".."),
              !isNeverTouch(project)
        else { return nil }
        return project
    }

    /// A single session entry (transcript file or its companion folder).
    static func sessionSpec(for path: String, home: String) -> Spec? {
        for location in sessionLocations(home: home) {
            guard let project = sessionProject(for: path, location: location) else { continue }
            let fileName = (path as NSString).lastPathComponent
            guard isSessionFileName(fileName, hasTimestampPrefix: location.hasTimestampPrefix) else { continue }
            return Spec(
                path: path,
                name: project,
                tool: location.tool,
                isOptIn: true,
                note: location.note,
                requiresQuitBundleID: nil,
                companionPaths: sessionCompanions(for: path)
            )
        }
        return nil
    }

    /// `<uuid>.jsonl` / `<uuid>` for Claude Code,
    /// `<timestamp>_<uuid>.jsonl` / `<timestamp>_<uuid>` for omp.
    static func isSessionFileName(_ name: String, hasTimestampPrefix: Bool) -> Bool {
        let base = name.hasSuffix(".jsonl") ? String(name.dropLast(".jsonl".count)) : name
        if !hasTimestampPrefix {
            return UUID(uuidString: base) != nil
        }
        guard let separator = base.lastIndex(of: "_"),
              separator > base.startIndex,
              UUID(uuidString: String(base[base.index(after: separator)...])) != nil
        else { return false }
        let stamp = base[..<separator]
        return stamp.contains("T") && !stamp.contains("/")
    }

    /// Readable project name from a Claude Code encoded directory such as
    /// `-Users-bbbadry--pencil-documents-282c4a1f-…`.
    static func projectDisplayName(fromEncodedDirectory name: String) -> String {
        let tokens = name
            .split(separator: "-")
            .map(String.init)
            .filter { token in
                guard token.count > 1 else { return false }
                // Drop UUID fragments and hash-like runs.
                return token.range(of: "^[0-9a-fA-F]{6,}$", options: .regularExpression) == nil
            }
        guard !tokens.isEmpty else { return name }
        return tokens.suffix(2).joined(separator: "-")
    }

    static func sessionDateText(_ date: Date) -> String {
        Fmt.dateTime(date)
    }

    // MARK: - Safety

    /// Paths that hold the user's work, settings, credentials or databases.
    /// Refused before any allow-list match and never offered as items.
    static func isNeverTouch(_ path: String) -> Bool {
        let components = (path as NSString).pathComponents
        let forbiddenDirectories: Set<String> = ["memory", "skills", "plugins", "hooks", "extensions"]
        if components.contains(where: forbiddenDirectories.contains) { return true }
        guard let last = components.last, !last.isEmpty else { return true }
        if last.hasPrefix(".credentials") { return true }
        if last.hasSuffix(".db") || last.hasSuffix(".db-shm") || last.hasSuffix(".db-wal")
            || last.hasSuffix(".db-journal") {
            return true
        }
        if last.hasSuffix(".lock") { return true }
        let forbiddenFiles: Set<String> = [
            "settings.json", "CLAUDE.md", "AGENTS.md", "keybindings.json",
            "config.json", "config.yml", "config.yaml", "config.toml",
            "auth.json", "mcp.json", "models.yml", "GEMINI.md",
            "remote-settings.json", "policy-limits.json",
        ]
        return forbiddenFiles.contains(last)
    }

    /// The allow-list entry for a path, or nil. `path` must already be
    /// normalized (no `..`, no NUL bytes) and not be a never-touch path.
    static func entry(for path: String, home: String) -> Spec? {
        guard !path.isEmpty,
              !path.utf8.contains(0),
              path == (path as NSString).standardizingPath,
              !isNeverTouch(path)
        else { return nil }
        if let exact = specs(home: home).first(where: { $0.path == path }) {
            return exact
        }
        return sessionSpec(for: path, home: home)
    }

    /// Whether the cleaner may remove this item: the path must resolve to an
    /// allow-list entry and every companion must be that entry's own
    /// companion, not an arbitrary extra path.
    static func accepts(item: CleanableItem, home: String) -> Bool {
        guard let entry = entry(for: item.path, home: home) else { return false }
        return item.companionPaths.allSatisfy { companion in
            companion == (companion as NSString).standardizingPath
                && !isNeverTouch(companion)
                && entry.companionPaths.contains(companion)
        }
    }

    /// Whether a session transcript is live work rather than history.
    ///
    /// The scan only offers transcripts untouched for `openSessionWindow`, and
    /// it records that timestamp on the row. A transcript written again after
    /// the scan belongs to a session the user resumed, so the cleaner refuses
    /// it instead of moving it out of the folder its agent is appending to.
    /// A row without a scan timestamp falls back to the window from `now`.
    static func isOpenSession(
        path: String,
        home: String,
        listedAt: Date?,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> Bool {
        guard sessionSpec(for: path, home: home) != nil else { return false }
        guard let attributes = try? fileManager.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date
        else { return false }
        if let listedAt {
            // One second of tolerance: a metadata read can round the
            // modification date written by the scan.
            return modified.timeIntervalSince(listedAt) > 1
        }
        return now.timeIntervalSince(modified) < openSessionWindow
    }

    /// Bundle identifier that must not be running while `path` is removed.
    static func quitRequiredBundleID(forPath path: String, home: String) -> String? {
        entry(for: path, home: home)?.requiresQuitBundleID
    }
}
