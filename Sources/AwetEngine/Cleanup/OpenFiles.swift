import Darwin
import Foundation

/// What the user's processes hold right now: open files, working directories, programs, and the paths they were
/// started with. Read once and asked many times.
struct OpenFiles: Sendable {
    /// Sorted, so everything inside one folder lies together.
    private let entries: [(path: String, program: String)]

    init(_ held: [String: String]) {
        entries = held.map { ($0.key, $0.value) }.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
    }

    static let none = OpenFiles([:])

    /// The program that holds something at or below `path`, or nil when it is free.
    func holder(of path: String) -> String? {
        let resolved = Self.real(path)
        return (resolved == path ? [path] : [path, resolved]).lazy.compactMap(holder(exactly:)).first
    }

    private func holder(exactly path: String) -> String? {
        if let entry = first(from: path), entry.path == path { return entry.program }
        guard let entry = first(from: path + "/"), entry.path.hasPrefix(path + "/") else { return nil }
        return entry.program
    }

    /// The first entry that does not come before `path`.
    private func first(from path: String) -> (path: String, program: String)? {
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].path.utf8.lexicographicallyPrecedes(path.utf8) { low = middle + 1 } else { high = middle }
        }
        return low < entries.count ? entries[low] : nil
    }

    /// The kernel names files by their real place: `/private/var`, never `/var`.
    private static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: - Reading the system

    /// Blocks for a moment, so never on the main thread. Awet itself is left out: it opens the folders it measures.
    static func read() -> OpenFiles {
        var held: [String: String] = [:]
        var paths = PathReader()
        for process in RunningProcess.all() where process.pid != getpid() {
            let name = process.name
            if !process.path.isEmpty { held[process.path] = name }
            for argument in process.arguments {
                // Also the value of `--folder=/a/b`.
                let value = argument.hasPrefix("/") ? argument : argument.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
                if value.hasPrefix("/"), value.count > 1 { held[value] = name }
            }
            paths.forEachPath(of: process.pid) { path in
                if held[path] == nil { held[path] = name }
            }
        }
        return OpenFiles(held)
    }

    /// Reads the working directory and open files of one process after another into the same buffers.
    private struct PathReader {
        private var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)

        mutating func forEachPath(of pid: pid_t, _ body: (String) -> Void) {
            var folders = proc_vnodepathinfo()
            let folderSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &folders, folderSize) == folderSize {
                Self.report(&folders.pvi_cdir.vip_path, body)
            }
            let stride = MemoryLayout<proc_fdinfo>.stride
            let needed = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / stride
            guard needed > 0 else { return }
            if needed + 32 > descriptors.count {
                descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: needed + 256)
            }
            let filled = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))) / stride
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            for index in 0..<max(0, filled) where descriptors[index].proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var file = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, descriptors[index].proc_fd, PROC_PIDFDVNODEPATHINFO, &file, size) == size else { continue }
                Self.report(&file.pvip.vip_path, body)
            }
        }

        private static func report<Tuple>(_ tuple: inout Tuple, _ body: (String) -> Void) {
            withUnsafeBytes(of: &tuple) { bytes in
                guard let start = bytes.baseAddress?.assumingMemoryBound(to: CChar.self), start.pointee != 0 else { return }
                body(String(cString: start))
            }
        }
    }
}

/// One process of this user, with the start of its command line.
struct RunningProcess: Sendable {
    let pid: pid_t
    let path: String
    let arguments: [String]

    /// What to call it on screen: `Brave Browser`, `node`.
    var name: String {
        let parts = path.split(separator: "/")
        // The outermost app, not the helper inside it.
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return RunningApps.tool(atPath: path, arguments: arguments)?.replacingOccurrences(of: "cli ", with: "")
            ?? parts.last.map(String.init) ?? "?"
    }

    /// Command lines are read only for the programs `needsArguments` picks.
    static func all(argumentsOf needsArguments: (String) -> Bool = { _ in true }) -> [RunningProcess] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var words = [UInt8](repeating: 0, count: argumentSpace)
        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0 else { return nil }
            let program = proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : ""
            let arguments = needsArguments(program) ? Self.arguments(of: pid, &words) : []
            guard !program.isEmpty || !arguments.isEmpty else { return nil }
            return RunningProcess(pid: pid, path: program, arguments: arguments)
        }
    }

    /// The system refuses a buffer smaller than what a process was started with, environment included.
    private static let argumentSpace: Int = {
        var limit: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.argmax", &limit, &size, nil, 0) == 0 && limit > 0 ? Int(limit) : 1 << 20
    }()

    /// Enough to tell a tool and the folder it works on, without keeping whole command lines.
    private static let mostArguments = 24

    /// Only the user's own processes answer. The environment that follows the arguments is never looked at.
    private static func arguments(of pid: pid_t, _ buffer: inout [UInt8]) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let total = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var place = MemoryLayout<Int32>.size
        // The program's own path comes first, filled up with zeros.
        while place < size, buffer[place] != 0 { place += 1 }
        while place < size, buffer[place] == 0 { place += 1 }
        var found: [String] = []
        while found.count < min(total, mostArguments), place < size {
            let end = buffer[place..<size].firstIndex(of: 0) ?? size
            found.append(String(decoding: buffer[place..<end], as: UTF8.self))
            place = end + 1
        }
        return found
    }
}

/// Why something that looks unused has to stay for now.
struct UseCheck: Sendable {
    let files: OpenFiles
    let now: Date
    /// How long nobody may have written into a cache whose owner is not known to be closed.
    let quietFor: TimeInterval

    static let quietTime: TimeInterval = 10 * 60

    /// `lastWrite` is known from measuring; without it the folder is read again.
    func reasonToWait(for path: String, home: URL, lastWrite: Date?? = nil, checksWrites: Bool) -> CleanRefusal? {
        if let holder = files.holder(of: path) { return .inUse(holder) }
        guard checksWrites, quietFor > 0, CacheOwner.of(path: path, home: home)?.isKnownWhenClosed != true else { return nil }
        let limit = now.addingTimeInterval(-quietFor)
        let isFresh = lastWrite.map { $0.map { $0 > limit } ?? false } ?? Self.isWritten(path, after: limit)
        return isFresh ? .justWritten : nil
    }

    /// Stops at the first thing that is newer.
    private static func isWritten(_ path: String, after limit: Date) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        if Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)) > limit { return true }
        guard info.st_mode & S_IFMT == S_IFDIR else { return false }
        let isFound = LockedBox(false)
        _ = FolderReader.read([path], collecting: ()) { _, _, entry in
            if let modified = entry.modified, modified > limit { isFound.withLock { $0 = true } }
            return entry.kind == .folder && !isFound.withLock { $0 }
        }
        return isFound.withLock { $0 }
    }
}
