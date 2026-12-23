import Foundation
import CoreServices
import AwetCore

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
            since: promptedAt ?? startedAt,
            process: pid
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

/// What one Codex log says so far. It only grows, so each reading goes on where the last one ended.
struct CodexLog {
    static let liveWindow: TimeInterval = 120
    /// A longer line holds output or a picture, never a change of state.
    static let longestLine = 1_000_000

    private enum Turn { case none, open, complete, aborted }
    private var id: String?
    private var cwd: String?
    private var started: Date?
    private var taskStarted: Date?
    private var turn = Turn.none
    /// The start of the first line that was not whole yet.
    private var offset: UInt64 = 0
    private var skipsLine = false
    private var seen: (size: UInt64, modified: Date)?

    mutating func update(from url: URL, size: UInt64, modified: Date) {
        if let seen, seen.size == size, seen.modified == modified { return }
        // Shorter than before: another file under the same name.
        if size < max(offset, seen?.size ?? 0) { self = CodexLog() }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil else { return }
        seen = (size, modified)
        var pending = Data()
        while let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let end = pending[start...].firstIndex(of: 0x0A) {
                if skipsLine { skipsLine = false } else { take(pending[start..<end]) }
                offset += UInt64(end - start + 1)
                start = end + 1
            }
            pending = Data(pending[start...])
            if skipsLine || pending.count > Self.longestLine {
                offset += UInt64(pending.count)
                pending = Data()
                skipsLine = true
            }
        }
        // Perhaps still being written. It is read once more next time, and says the same then.
        if !pending.isEmpty { take(pending) }
    }

    private mutating func take(_ line: Data) {
        guard let object = JSONValue.object(line), let payload = object["payload"] as? [String: Any] else { return }
        switch object["type"] as? String {
        case "session_meta":
            if id == nil { id = payload["id"] as? String }
            if cwd == nil { cwd = payload["cwd"] as? String }
            if started == nil { started = JSONValue.date(payload["timestamp"]) }
        case "event_msg":
            switch payload["type"] as? String {
            case "task_started":
                turn = .open
                taskStarted = JSONValue.date(object["timestamp"]) ?? taskStarted
            case "task_complete": turn = .complete
            case "turn_aborted": turn = .aborted
            default: break
            }
        default: break
        }
    }

    func session(at url: URL, modifiedAt: Date, now: Date) -> AgentSession? {
        guard let cwd, !cwd.isEmpty else { return nil }
        // A turn that is open but quiet may be a long command or a dead process; neither is a finish. A stopped one is
        // no finish either.
        if turn == .aborted || turn == .open && now.timeIntervalSince(modifiedAt) > Self.liveWindow { return nil }
        let folder = URL(fileURLWithPath: cwd)
        return AgentSession(
            id: id ?? url.deletingPathExtension().lastPathComponent,
            tool: .codex,
            project: folder.lastPathComponent,
            folder: folder,
            state: turn == .open ? .working : .done,
            since: taskStarted ?? started ?? modifiedAt
        )
    }
}

/// The logs of the last readings, kept between them. Only the files of the latest reading stay.
final class CodexLogs: @unchecked Sendable {
    private let lock = NSLock()
    private var logs: [String: CodexLog] = [:]
    var count: Int { lock.withLock { logs.count } }

    func sessions(of files: [(url: URL, size: UInt64, modified: Date)], now: Date) -> [AgentSession] {
        lock.withLock {
            let paths = Set(files.map(\.url.path))
            logs = logs.filter { paths.contains($0.key) }
            return files.compactMap { file in
                logs[file.url.path, default: CodexLog()].update(from: file.url, size: file.size, modified: file.modified)
                return logs[file.url.path]?.session(at: file.url, modifiedAt: file.modified, now: now)
            }
        }
    }
}

struct SessionsReader: Sendable {
    var homeDirectory: URL
    var isProcessAlive: @Sendable (Int32) -> Bool
    var codexLogs = CodexLogs()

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
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [(url: URL, size: UInt64, modified: Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let modified = values?.contentModificationDate ?? Date(timeIntervalSince1970: 0)
            if now.timeIntervalSince(modified) <= 24 * 3600 {
                files.append((url, UInt64(values?.fileSize ?? 0), modified))
            }
        }
        files.sort { $0.modified > $1.modified }
        var seen = Set<String>()
        return codexLogs.sessions(of: Array(files.prefix(20)), now: now).filter { seen.insert($0.id).inserted }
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
            // The first change is told at once, the next ones at most once a second: Codex writes all the time.
            1,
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
