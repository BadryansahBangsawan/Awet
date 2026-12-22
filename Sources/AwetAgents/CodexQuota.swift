import Foundation
import AwetCore

/// Parses `account/rateLimits/read` from the Codex app server. Unknown fields are ignored.
enum CodexRateLimitsParser {
    static func quota(fromResponse object: [String: Any], now: Date) -> AgentQuota? {
        guard let result = object["result"] as? [String: Any] else { return nil }
        if let limits = result["rateLimits"] as? [String: Any],
           let quota = quota(fromRateLimits: limits, now: now) {
            return quota
        }
        if let byLimit = result["rateLimitsByLimitId"] as? [String: Any],
           let codex = byLimit["codex"] as? [String: Any] {
            return quota(fromRateLimits: codex, now: now)
        }
        return nil
    }

    static func quota(fromRateLimits limits: [String: Any], now: Date) -> AgentQuota? {
        var session: QuotaWindow?
        var weekly: QuotaWindow?
        for key in ["primary", "secondary"] {
            guard let window = window(limits[key]) else { continue }
            if let minutes = window.minutes {
                if minutes <= 600 {
                    if session == nil { session = window.quota }
                } else if minutes >= 1440 {
                    if weekly == nil { weekly = window.quota }
                }
            } else if key == "primary" {
                if session == nil { session = window.quota }
            } else {
                if weekly == nil { weekly = window.quota }
            }
        }
        guard session != nil || weekly != nil else { return nil }
        return AgentQuota(tool: .codex, session: session, weekly: weekly, readAt: now)
    }

    private static func window(_ raw: Any?) -> (quota: QuotaWindow, minutes: Double?)? {
        guard let dict = raw as? [String: Any], let used = JSONValue.double(dict["usedPercent"]) else { return nil }
        let remaining = min(1, max(0, 1 - used / 100))
        let resets = JSONValue.date(dict["resetsAt"])
        return (QuotaWindow(remaining: remaining, resetsAt: resets), JSONValue.double(dict["windowDurationMins"]))
    }
}

/// Runs `codex app-server --stdio`, sends initialize + account/rateLimits/read, and stops the server.
/// No thread or turn is started, so no model call or quota is spent.
struct CodexQuotaReader: Sendable {
    var launcher: any ProcessLauncher
    var timeout: TimeInterval = 6

    func read(executable: URL, cwd: URL, now: Date) async -> AgentQuota? {
        let state = CodexResponseState()
        let box = ProcessBox()
        let request = ProcessRequest(executable: executable, arguments: ["app-server", "--stdio"], cwd: cwd)
        let process: any RunningProcess
        do {
            process = try launcher.launch(request, onLine: { line in
                guard let object = JSONValue.object(line), let id = JSONValue.int(object["id"]) else { return }
                if id == 0 {
                    if let initialized = JSONRPC.line(["method": "initialized", "params": [:] as [String: Any]]) {
                        box.process?.write(initialized)
                    }
                    if let read = JSONRPC.line(["id": 1, "method": "account/rateLimits/read", "params": [:] as [String: Any]]) {
                        box.process?.write(read)
                    }
                } else if id == 1 {
                    state.finish(JSONRPC.data(object))
                }
            }, onExit: { _ in
                state.finish(nil)
            })
        } catch {
            return nil
        }
        box.process = process
        defer { process.terminate() }
        if let initialize = JSONRPC.line([
            "id": 0,
            "method": "initialize",
            "params": ["clientInfo": ["name": "awet", "title": "Awet", "version": "0.1.0"]],
        ]) {
            process.write(initialize)
        }

        let response: Data? = await withTaskGroup(of: Data?.self) { group in
            group.addTask { await state.wait() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.01, timeout) * 1_000_000_000))
                state.finish(nil)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let response, let object = JSONValue.object(response) else { return nil }
        return CodexRateLimitsParser.quota(fromResponse: object, now: now)
    }
}

final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (any RunningProcess)?

    var process: (any RunningProcess)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

final class CodexResponseState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data?, Never>?
    private var result: Data?
    private var finished = false

    func wait() async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            lock.lock()
            if finished {
                let value = result
                lock.unlock()
                continuation.resume(returning: value)
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }
    }

    func finish(_ value: Data?) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        result = value
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}
