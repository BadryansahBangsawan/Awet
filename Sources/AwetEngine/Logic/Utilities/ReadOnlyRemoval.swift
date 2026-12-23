import Darwin
import Foundation

/// Deletes folders whose own files were made read-only, as Go does with every module it downloads.
enum ReadOnlyRemoval {
    static func remove(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch where isRefused(error) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, unlock(url.path) else { throw error }
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func isRefused(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteNoPermissionError { return true }
            if error.domain == NSPOSIXErrorDomain, error.code == Int(EACCES) || error.code == Int(EPERM) { return true }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// Gives the user back the right to write into their own folders below `path`. Never follows a link.
    private static func unlock(_ path: String) -> Bool {
        guard let start = strdup(path) else { return false }
        defer { free(start) }
        var roots: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return false }
        defer { fts_close(walk) }
        var isChanged = false
        while let entry = fts_read(walk) {
            guard entry.pointee.fts_info == UInt16(FTS_D), let info = entry.pointee.fts_statp,
                  info.pointee.st_uid == getuid(), info.pointee.st_mode & S_IRWXU != S_IRWXU else { continue }
            if lchmod(entry.pointee.fts_accpath, (info.pointee.st_mode & 0o7777) | S_IRWXU) == 0 { isChanged = true }
        }
        return isChanged
    }
}
