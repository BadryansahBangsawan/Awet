import Darwin
import Foundation

/// Size that actually comes back when an item is deleted.
///
/// APFS copies (clones) share their blocks with the original: the Finders
/// apparent size claims gigabytes while deleting the clone frees almost
/// nothing. `ATTR_CMNEXT_PRIVATESIZE` from `getattrlist` reports the bytes
/// trapped inside no clone or snapshot, which is what the uninstall screen
/// must promise. Directories are summed from their contents.
enum PrivateSize {

    /// Bytes freed immediately by deleting `url` itself. nil when the
    /// attribute cannot be read, so callers can fall back.
    static func of(_ url: URL) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buffer = [UInt8](repeating: 0, count: 16)
        let status = buffer.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return -1 }
            return getattrlist(url.path, &list, base, raw.count, UInt32(FSOPT_ATTR_CMN_EXTENDED))
        }
        guard status == 0, buffer.count >= 12 else { return nil }
        return buffer.withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
        }
    }

    /// Recursive private size for a file or folder. Symlinks count as zero:
    /// deleting a link frees no target blocks. Falls back to the allocated
    /// size for files whose file system does not answer `getattrlist`.
    static func total(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        if values?.isSymbolicLink == true { return 0 }
        if values?.isDirectory == true {
            var total: Int64 = of(url) ?? 0
            guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
                options: []
            ) else { return total }
            for case let child as URL in enumerator {
                if Task.isCancelled { break }
                let childValues = try? child.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                if childValues?.isSymbolicLink == true { continue }
                guard childValues?.isRegularFile == true else { continue }
                total = total.saturatedSum(allocatedSize(of: child))
            }
            return total
        }
        return allocatedSize(of: url)
    }

    private static func allocatedSize(of url: URL) -> Int64 {
        if let privateSize = of(url) { return privateSize }
        if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) {
            if let size = values.totalFileAllocatedSize { return Int64(size) }
            if let size = values.fileAllocatedSize { return Int64(size) }
            if let size = values.fileSize { return Int64(size) }
        }
        return 0
    }
}
