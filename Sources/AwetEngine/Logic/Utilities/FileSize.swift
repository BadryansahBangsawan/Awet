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

    /// `ATTR_CMNEXT_PRIVATESIZE` from `<sys/attr.h>`; requested in `forkattr`
    /// together with `FSOPT_ATTR_CMN_EXTENDED`.
    private static let cmnExtPrivateSize: attrgroup_t = 0x0000_0008
    private static let fsOptAttrCMNExtended: UInt32 = 0x0000_0020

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
            return directorySize(of: url)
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

    /// What comes back when the whole folder goes, hidden files included.
    static func directorySize(of url: URL) -> Int64 { directorySizes(of: [url])[0] }

    /// The same for many folders at once, in the order they were given.
    static func directorySizes(of folders: [URL]) -> [Int64] { measure(folders).map(\.bytes) }

    struct Measure {
        var bytes: Int64 = 0
        /// The last time anything inside was written, or nil in an empty folder.
        var lastWrite: Date?
    }

    /// Size and last write of a file or folder, from one walk.
    static func measure(_ url: URL) -> Measure {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return Measure() }
        if info.st_mode & S_IFMT == S_IFDIR { return measure([url])[0] }
        return Measure(bytes: privateSize(of: url) ?? 0, lastWrite: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
    }

    static func measure(_ folders: [URL]) -> [Measure] {
        struct Name: Hashable {
            var root: Int
            var file: UInt64
        }
        struct Part {
            var sizes: [Int: Int64] = [:]
            var writes: [Int: Date] = [:]
            /// Files with several names: how many of them were met here, how many there are, and the size.
            var linked: [Name: (met: Int, names: Int, bytes: Int64)] = [:]
        }
        let parts = FolderReader.read(folders.map(\.path), collecting: Part()) { part, place, entry in
            if let modified = entry.modified, modified > part.writes[place.root] ?? .distantPast { part.writes[place.root] = modified }
            guard entry.kind == .file else { return true }
            if entry.linkCount > 1 {
                let name = Name(root: place.root, file: entry.fileID)
                part.linked[name, default: (0, entry.linkCount, entry.bytes)].met += 1
            } else {
                part.sizes[place.root, default: 0] = part.sizes[place.root, default: 0].saturatedSum(entry.bytes)
            }
            return false
        }
        var found = [Measure](repeating: Measure(), count: folders.count)
        var linked: [Name: (met: Int, names: Int, bytes: Int64)] = [:]
        for part in parts {
            for (root, bytes) in part.sizes { found[root].bytes = found[root].bytes.saturatedSum(bytes) }
            for (root, date) in part.writes { found[root].lastWrite = max(found[root].lastWrite ?? date, date) }
            linked.merge(part.linked) { ($0.met + $1.met, $0.names, $0.bytes) }
        }
        // Such a file only frees its space when its last name goes. pnpm keeps second names outside the folder.
        for (name, file) in linked where file.met == file.names {
            found[name.root].bytes = found[name.root].bytes.saturatedSum(file.bytes)
        }
        return found
    }
}
