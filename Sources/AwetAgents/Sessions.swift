import Foundation
import CoreServices
import AwetCore

enum SessionsFile {
    static func forEachLine(at url: URL, _ body: (String) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        var pending = Data()
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 64 * 1024)
            } catch {
                break
            }
            guard let chunk, !chunk.isEmpty else { break }
            pending.append(chunk)
            while let index = pending.firstIndex(of: 0x0A) {
                let lineData = pending.subdata(in: pending.startIndex..<index)
                pending.removeSubrange(pending.startIndex...index)
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty { body(line) }
            }
            if pending.count > 1_000_000 { pending.removeAll() }
        }
        if !pending.isEmpty, let line = String(data: pending, encoding: .utf8), !line.isEmpty { body(line) }
    }
}

enum ClaudeSessionParser {
    static func session(from data: Data, isAlive: (Int32) -> Bool) -> AgentSession? {
        guard let root = JSONValue.object(data) else { return nil }
        guard let pid = JSONValue.int(root["pid"]).flatMap(Int32.init(exactly:)), pid > 0, isAlive(pid) else { return nil }
        guard let cwd = root["cwd"] as? String, !cwd.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: cwd)
        let sessionID = (root["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "claude-\(pid)"
        let startedAt = JSONValue.double(root["startedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(timeIntervalSince1970: 0)
        // The user's last task, so "how long it worked" is about that task and not the whole session.
        let promptedAt = JSONValue.double(root["promptedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        return AgentSession(
            id: sessionID,
            tool: .claudeCode,
            project: folder.lastPathComponent,
            folder: folder,
            state: state(status: root["status"] as? String),
            since: promptedAt ?? startedAt
        )
    }

    static func state(status: String?) -> AgentSession.State {
        switch (status ?? "").lowercased() {
        case "busy", "working", "running": return .working
        case "blocked", "needsyou", "needs_you", "needs_input", "waiting", "awaiting", "awaiting_input": return .needsYou
        default: return .done
        }
    }
}

struct CodexRolloutParser {
    static let liveWindow: TimeInterval = 120

    static func session(at url: URL, modifiedAt: Date, now: Date) -> AgentSession? {
        var id: String?
        var cwd: String?
        var started: Date?
        var taskStarted: Date?
        var active = false
        SessionsFile.forEachLine(at: url) { line in
            guard let object = JSONValue.object(line) else { return }
            switch object["type"] as? String {
            case "session_meta":
                guard let payload = object["payload"] as? [String: Any] else { return }
                if id == nil { id = payload["id"] as? String }
                if cwd == nil { cwd = payload["cwd"] as? String }
                if started == nil { started = JSONValue.date(payload["timestamp"]) }
            case "event_msg":
                guard let payload = object["payload"] as? [String: Any], let type = payload["type"] as? String else { return }
                switch type {
                case "task_started":
                    active = true
                    taskStarted = JSONValue.date(object["timestamp"]) ?? taskStarted
                case "task_complete": active = false
                default: break
                }
            default:
                break
            }
        }
        guard let cwd, !cwd.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: cwd)
        // A turn that is open but quiet may be a long command or a dead process; neither is a finish.
        if active, now.timeIntervalSince(modifiedAt) > liveWindow { return nil }
        return AgentSession(
            id: id ?? url.deletingPathExtension().lastPathComponent,
            tool: .codex,
            project: folder.lastPathComponent,
            folder: folder,
            state: active ? .working : .done,
            since: taskStarted ?? started ?? modifiedAt
        )
    }
}

struct SessionsReader: Sendable {
    var homeDirectory: URL
    var isProcessAlive: @Sendable (Int32) -> Bool

    static func defaultProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    static func watchRoots(homeDirectory: URL) -> [URL] {
        [
            homeDirectory.appendingPathComponent(".claude/sessions"),
            homeDirectory.appendingPathComponent(".codex/sessions"),
        ]
    }

    func read(now: Date) -> [AgentSession] {
        var all = readClaude()
        all += readCodex(now: now)
        return all.sorted { left, right in
            if left.since != right.since { return left.since > right.since }
            if left.tool != right.tool { return left.tool.rawValue < right.tool.rawValue }
            return left.id < right.id
        }
    }

    private func readClaude() -> [AgentSession] {
        let folder = homeDirectory.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return [] }
        var sessions: [AgentSession] = []
        for file in files where file.pathExtension == "json" {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0, size < 256 * 1024 else { continue }
            guard let data = try? Data(contentsOf: file) else { continue }
            if let session = ClaudeSessionParser.session(from: data, isAlive: isProcessAlive) {
                sessions.append(session)
            }
        }
        return sessions
    }

    private func readCodex(now: Date) -> [AgentSession] {
        let root = homeDirectory.appendingPathComponent(".codex/sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [(url: URL, modified: Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let modified = values?.contentModificationDate ?? Date(timeIntervalSince1970: 0)
            if now.timeIntervalSince(modified) <= 24 * 3600 {
                files.append((url, modified))
            }
        }
        files.sort { $0.modified > $1.modified }
        var seen = Set<String>()
        var sessions: [AgentSession] = []
        for file in files.prefix(20) {
            guard let session = CodexRolloutParser.session(at: file.url, modifiedAt: file.modified, now: now) else { continue }
            if seen.insert(session.id).inserted { sessions.append(session) }
        }
        return sessions
    }
}

protocol SessionWatching: AnyObject {
    func start(watching roots: [URL], onChange: @escaping @Sendable () -> Void)
    func stop()
}

/// Recursive file watching with FSEvents (coalesced by the OS) instead of polling timers.
final class FSEventSessionWatcher: SessionWatching, @unchecked Sendable {
    private let queue = DispatchQueue(label: "awet.agents.watch")
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var handler: (@Sendable () -> Void)?
    private var active = false

    func start(watching roots: [URL], onChange: @escaping @Sendable () -> Void) {
        stop()
        // Also those that do not exist yet: the tool makes its folder at its first run.
        let paths = roots.map(Self.realPath)
        guard !paths.isEmpty else { return }

        lock.lock()
        handler = onChange
        active = true
        lock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FSEventSessionWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.fire()
        }
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        ) else {
            lock.lock()
            active = false
            handler = nil
            lock.unlock()
            return
        }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)

        lock.lock()
        stream = created
        lock.unlock()
    }

    func stop() {
        let current: FSEventStreamRef? = {
            lock.lock()
            defer { lock.unlock() }
            active = false
            handler = nil
            let value = stream
            stream = nil
            return value
        }()
        guard let current else { return }
        queue.sync {
            FSEventStreamStop(current)
            FSEventStreamInvalidate(current)
            FSEventStreamRelease(current)
        }
    }

    deinit {
        stop()
    }

    /// Events carry real paths, and macOS resolves links only in paths that exist. So the existing part is resolved here.
    private static func realPath(_ url: URL) -> String {
        guard let found = realpath(url.path, nil) else {
            let parent = url.deletingLastPathComponent()
            return parent.path == url.path ? url.path : (realPath(parent) as NSString).appendingPathComponent(url.lastPathComponent)
        }
        defer { free(found) }
        return String(cString: found)
    }

    private func fire() {
        lock.lock()
        let running = active
        let callback = handler
        lock.unlock()
        guard running else { return }
        callback?()
    }
}
