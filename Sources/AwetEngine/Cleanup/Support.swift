import AwetCore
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

    /// Working folders of macOS itself; nobody promises that they are junk.
    static func isOfMacOS(_ name: String) -> Bool { name.lowercased().hasPrefix("com.apple.") }

    /// Caches of compilers, which make them again on the next run, by folder name.
    static var builtCaches: [String: String] {
        ["clang": t("Cache modul Clang"), "node-compile-cache": t("Cache kompilasi Node")]
    }

    /// These need no three days: nobody writing in them now is enough.
    static func quietTime(of name: String) -> TimeInterval {
        builtCaches[name] == nil ? TmpJunkPolicy.staleAfter : UseCheck.quietTime
    }

    /// True when `path` is a direct child entry under one of `roots`. Nested
    /// paths are refused so a replayed item can never widen the allow list.
    static func isEntry(_ path: String, roots: [URL]) -> Bool {
        guard !isOfMacOS((path as NSString).lastPathComponent) else { return false }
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
