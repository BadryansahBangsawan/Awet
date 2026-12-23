import Foundation

/// Safety policy for entries directly under the system temporary directories.
/// macOS itself periodically clears these, but "anything in /tmp is junk" is
/// false on a working machine: the owner's /tmp holds live git worktrees
/// (tens of GB) and other tools' scratch state. An entry is only offered when
/// it is provably unused: owned by the current user, a plain file or folder,
/// quiet for at least three days, and free of repositories and sockets.
enum TmpJunkPolicy {
    /// /tmp is a symlink to /private/tmp on macOS; the real path is listed so
    /// entries are not offered twice under two spellings.
    static let roots = ["/private/tmp", "/private/var/tmp"]

    /// Same idea as macOS's own periodic /tmp cleanup.
    static let staleAfter: TimeInterval = 3 * 24 * 60 * 60

    struct Inspection {
        let size: Int64
        let newestModification: Date?
        let containsGit: Bool
        let containsSocket: Bool
        let rejectionReason: String?

        var isOfferable: Bool { rejectionReason == nil }
    }

    /// True when `path` sits inside one of the managed temp roots. Both path
    /// spellings are accepted: /tmp is a symlink to /private/tmp, and
    /// Foundation may resolve one to the other depending on the process.
    static func contains(_ path: String) -> Bool {
        let candidates = [
            (path as NSString).standardizingPath,
            (path as NSString).resolvingSymlinksInPath,
        ]
        return candidates.contains { candidate in
            rootPrefixes.contains { candidate.hasPrefix($0) }
        }
    }

    private static let rootPrefixes: [String] = roots.flatMap { root in
        [root + "/", (root as NSString).resolvingSymlinksInPath + "/"]
    }

    /// The quick half of `inspect`: false when the entry itself changed a short while ago, so nobody has to walk it.
    static func isQuiet(_ path: String, now: Date, for quietTime: TimeInterval = staleAfter) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) >= quietTime
    }

    /// `quietFor` is how long nothing inside may have changed.
    static func inspect(
        path: String,
        now: Date,
        quietFor: TimeInterval = staleAfter,
        fileManager: FileManager = .default
    ) -> Inspection {
        func rejected(_ reason: String, size: Int64 = 0, newest: Date? = nil) -> Inspection {
            Inspection(size: size, newestModification: newest, containsGit: false, containsSocket: false, rejectionReason: reason)
        }
        let isTooFresh = quietFor == staleAfter ? "was modified less than three days ago" : "was modified a short while ago"

        guard let attributes = try? fileManager.attributesOfItem(atPath: path),
              let fileType = attributes[.type] as? FileAttributeType else {
            return rejected("cannot read its attributes")
        }
        guard fileType != .typeSymbolicLink else {
            return rejected("is a symbolic link")
        }
        guard fileType == .typeRegular || fileType == .typeDirectory else {
            return rejected("is not a regular file or directory")
        }
        guard let ownerID = attributes[.ownerAccountID] as? NSNumber,
              ownerID.uint32Value == getuid() else {
            return rejected("is not owned by the current user")
        }

        let modified = attributes[.modificationDate] as? Date
        if fileType == .typeRegular {
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard let modified, now.timeIntervalSince(modified) >= quietFor else {
                return rejected(isTooFresh, size: size, newest: modified)
            }
            return Inspection(
                size: size, newestModification: modified, containsGit: false, containsSocket: false, rejectionReason: nil)
        }

        // Directory: one walk collects the size, the newest modification anywhere
        // inside, repositories, sockets and mounted disks. The first thing that
        // speaks against it ends the walk.
        struct Part {
            var size: Int64 = 0
            var newest = Date.distantPast
            var containsGit = false
            var containsSocket = false
            var containsDisk = false
        }
        let isDecided = LockedBox(false)
        let parts = FolderReader.read([path], collecting: Part()) { part, _, entry in
            part.size += entry.allocated
            // Any `.git` entry at any depth is live work: a directory for a
            // repository, a file for a linked worktree.
            part.containsGit = part.containsGit || entry.name == ".git"
            part.containsSocket = part.containsSocket || entry.kind == .socket
            part.containsDisk = part.containsDisk || entry.isMountPoint
            part.newest = max(part.newest, entry.modified ?? now)
            if part.containsGit || part.containsSocket || part.containsDisk || now.timeIntervalSince(part.newest) < quietFor {
                isDecided.withLock { $0 = true }
            }
            return entry.kind == .folder && !isDecided.withLock { $0 }
        }

        let newest = parts.map(\.newest).reduce(modified ?? now, max)
        let containsGit = parts.contains(where: \.containsGit)
        let containsSocket = parts.contains(where: \.containsSocket)
        let reason: String? =
            if containsGit {
                "contains a git repository or worktree"
            } else if containsSocket {
                "contains a socket for a running service"
            } else if parts.contains(where: \.containsDisk) {
                "contains a mounted disk"
            } else if now.timeIntervalSince(newest) < quietFor {
                isTooFresh
            } else if Task.isCancelled {
                "could not be verified"
            } else {
                nil
            }
        return Inspection(
            size: parts.reduce(0) { $0 + $1.size }, newestModification: newest, containsGit: containsGit,
            containsSocket: containsSocket, rejectionReason: reason)
    }
}
