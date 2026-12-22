import Darwin
import Foundation

/// The per-user cache (`C`) and temp (`T`) folders under `/private/var/folders`.
/// Only direct children older than three days are ever offered, and only when
/// the owning user still owns them.
enum VarFolderPolicy {
    /// `confstr` returns the user's C and T roots. Resolved so comparisons match
    /// the paths handed to the cleaner after symlink resolution.
    static let defaultRoots: [URL] = {
        var roots: [URL] = []
        for key in [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR] {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = confstr(key, &buffer, buffer.count)
            guard length > 0 else { continue }
            let path = String(cString: buffer)
            guard path.hasPrefix("/") else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            if !roots.contains(url) { roots.append(url) }
        }
        return roots
    }()

    static func normalizedRoots(_ roots: [URL]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for root in roots {
            var path = root.resolvingSymlinksInPath().standardizedFileURL.path
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), path != "/", seen.insert(path).inserted else { continue }
            result.append(path)
        }
        return result
    }

    /// True when `path` is a direct child entry under one of `roots`. Nested
    /// paths are refused so a replayed item can never widen the allow list.
    static func isEntry(_ path: String, roots: [URL]) -> Bool {
        let candidates = [
            (path as NSString).standardizingPath,
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path,
        ]
        for root in normalizedRoots(roots) {
            let prefix = root + "/"
            for candidate in candidates where candidate.hasPrefix(prefix) {
                let remainder = candidate.dropFirst(prefix.count)
                if !remainder.isEmpty, !remainder.contains("/") { return true }
            }
        }
        return false
    }
}

/// Serializes a synchronous operation across concurrent async callers. Unlike
/// an actor method, the work cannot interleave at an `await`.
actor SerialGate {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        if waiters.isEmpty {
            locked = false
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }

    func run<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try work()
    }
}

/// Small thread-safe box for a synchronous callback that runs on another actor
/// and reports back a value (the Trash destination of a removed item).
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}
