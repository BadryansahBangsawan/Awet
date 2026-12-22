import Darwin
import Foundation

extension Int64 {
    /// Multiplication that clamps instead of wrapping or trapping.
    ///
    /// Sizes are read from `stat` and from filesystem metadata: a corrupt or
    /// hostile block count must not be able to wrap a total into a negative
    /// "freed space" figure.
    func saturatedProduct(_ factor: Int64) -> Int64 {
        let (result, overflow) = multipliedReportingOverflow(by: factor)
        guard overflow else { return result }
        return (self < 0) == (factor < 0) ? .max : .min
    }

    /// Addition that clamps instead of wrapping or trapping.
    func saturatedSum(_ other: Int64) -> Int64 {
        let (result, overflow) = addingReportingOverflow(other)
        guard overflow else { return result }
        return other > 0 ? .max : .min
    }
}

/// Allocated-size calculation that works for both files and directories.
///
/// `URLResourceValues.totalFileAllocatedSize` does **not** recurse: on a
/// directory URL it returns only the directory inode's own allocation
/// (~96 bytes to a few KB on APFS), not the sum of the bundle's contents.
/// Reading it directly on an `.app` bundle or a support folder is what made
/// items display as a handful of bytes. For directories we enumerate and sum
/// the regular files instead.
///
/// Every figure is the private size (`ATTR_CMNEXT_PRIVATESIZE`): the bytes
/// that are not trapped inside an APFS clone or snapshot and would really be
/// freed if the item were deleted. A clone whose blocks are still referenced
/// by another file reports zero, so Awet never promises space it cannot free.
enum FileSizeCalculator {
    private static let fileManager = FileManager.default

    /// `ATTR_CMNEXT_PRIVATESIZE` from `<sys/attr.h>`; requested in `forkattr`
    /// together with `FSOPT_ATTR_CMN_EXTENDED`.
    private static let cmnExtPrivateSize: attrgroup_t = 0x0000_0008
    private static let fsOptAttrCMNExtended: UInt32 = 0x0000_0020

    /// On-disk allocated size of `url`. Recurses into directories.
    /// Returns `nil` if the item can't be read at all.
    static func size(of url: URL) -> Int64? {
        privateSize(of: url, fileManager: fileManager)
    }

    /// Bytes that would really be freed when `url` is deleted. Directories are
    /// walked recursively; symlinks are never followed.
    static func privateSize(of url: URL, fileManager: FileManager = .default) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        // Treat a symlink as a file (size of the link itself), never recursing
        // into its target. `.isDirectoryKey` resolves symlinks, so without this
        // guard a top-level symlink-to-directory would be walked as the target's
        // full tree — inflating the size, escaping the item's real footprint,
        // and mismatching deletion (removeItem deletes only the link). Check
        // isSymbolicLink first so the directory branch only sees real dirs.
        if values?.isSymbolicLink != true, values?.isDirectory == true {
            return directorySize(of: url, fileManager: fileManager)
        }
        return fileSize(of: url, fileManager: fileManager)
    }

    /// Private size of one regular file, or `nil` when the filesystem does not
    /// report it. A successful zero is a real answer (the file's blocks are
    /// shared with a clone or snapshot) and is returned as zero.
    static func privateFileSize(atPath path: String) -> Int64? {
        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attributes.forkattr = cmnExtPrivateSize
        var buffer = [UInt8](repeating: 0, count: 16)
        let status = path.withCString { filePath in
            getattrlist(filePath, &attributes, &buffer, buffer.count, fsOptAttrCMNExtended)
        }
        guard status == 0 else { return nil }
        let length = Int(buffer[0])
            | Int(buffer[1]) << 8
            | Int(buffer[2]) << 16
            | Int(buffer[3]) << 24
        guard length >= 8 else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(buffer[4 + index]) << (8 * UInt64(index))
        }
        return value > UInt64(Int64.max) ? Int64.max : Int64(value)
    }

    private static func fileSize(of url: URL, fileManager: FileManager) -> Int64? {
        if let privateSize = privateFileSize(atPath: url.path) {
            return privateSize
        }
        if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]),
           let size = values.totalFileAllocatedSize {
            return Int64(size)
        }
        if let values = try? url.resourceValues(forKeys: [.fileAllocatedSizeKey]),
           let size = values.fileAllocatedSize {
            return Int64(size)
        }
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return nil }
        return size
    }

    /// What comes back when the whole folder goes. `onFile` hears every entry,
    /// for a progress line.
    static func directorySize(
        of url: URL,
        fileManager: FileManager = .default,
        onFile: (String) -> Void = { _ in }
    ) -> Int64 {
        // No .skipsHiddenFiles: every caller deletes or trashes the whole
        // subtree, hidden entries included. Skipping them here under-reported
        // the freed size of every directory item.
        let keys: [URLResourceKey] = [
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey, .linkCountKey,
        ]
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        let keySet = Set(keys)
        var total: Int64 = 0
        var links = HardLinkTally()
        var hasMore = true
        while hasMore, !Task.isCancelled {
            // Each entry leaves temporary objects behind; drained here, a walk
            // over a million files stays small.
            autoreleasepool {
                guard let fileURL = enumerator.nextObject() as? URL else {
                    hasMore = false
                    return
                }
                onFile(fileURL.path)
                // Skip symlinks so we don't double-count or follow links that
                // escape the directory. Only sum regular-file payload.
                guard let values = try? fileURL.resourceValues(forKeys: keySet),
                      values.isSymbolicLink != true, values.isRegularFile == true else { return }
                if let count = values.linkCount, count > 1,
                   !links.isLastLink(atPath: fileURL.path, linkCount: count) { return }
                let allocated = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0
                total = total.saturatedSum(privateFileSize(atPath: fileURL.path) ?? Int64(allocated))
            }
        }
        return total
    }
}

/// A file with several names only frees its space when the last name goes.
/// pnpm keeps such second names outside the folder that is being removed.
private struct HardLinkTally {
    private struct Identity: Hashable {
        var device: dev_t
        var inode: ino_t
    }
    private var seen: [Identity: Int] = [:]

    mutating func isLastLink(atPath path: String, linkCount: Int) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        let count = seen[Identity(device: info.st_dev, inode: info.st_ino), default: 0] + 1
        seen[Identity(device: info.st_dev, inode: info.st_ino)] = count
        return count == linkCount
    }
}
