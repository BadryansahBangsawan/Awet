import Darwin
import Foundation

/// Reads folders in batches: names, kinds, dates and sizes come from one system call, so nothing has to be
/// asked per file. On a build folder with 170,000 files that takes seconds where `FileManager` takes minutes.
final class FolderReader {
    enum Kind { case folder, file, link, socket, other }

    struct Entry {
        var name = ""
        var kind = Kind.other
        var modified: Date?
        var fileID: UInt64 = 0
        var linkCount = 1
        var allocated: Int64 = 0
        /// Bytes no clone or snapshot shares. Nil where the disk cannot tell.
        var privateSize: Int64?
        var isMountPoint = false
        /// What deleting this file would free.
        var bytes: Int64 { privateSize ?? allocated }
    }

    private static let bufferSize = 64 * 1024
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
    deinit { buffer.deallocate() }

    /// Where an entry was found.
    struct Place {
        /// Position in the list of roots.
        var root: Int
        /// The folder the entry is in.
        var folder: String
        /// 1 for what is directly in the root.
        var level: Int
    }

    /// Enough to keep a disk busy without taking the Mac over.
    private static let workers = 8

    /// Every entry below `roots`, several folders at a time. Each worker collects into a part of its own, so
    /// `visit` needs no lock; the caller adds the parts up. `visit` answers whether to go into a folder.
    /// Links and other disks are never entered. Stops early when the task is cancelled.
    static func read<Part>(
        _ roots: [String], collecting empty: Part, _ visit: (_ part: inout Part, _ place: Place, _ entry: Entry) -> Bool
    ) -> [Part] {
        let queue = Queue(roots.enumerated().map { Place(root: $0.offset, folder: $0.element, level: 1) })
        let parts = LockedBox<[Part]>([])
        withUnsafeCurrentTask { task in
            DispatchQueue.concurrentPerform(iterations: workers) { _ in
                let reader = FolderReader()
                var part = empty
                while let place = queue.next() {
                    var inside: [Place] = []
                    if task?.isCancelled != true {
                        reader.read(place.folder) { entry in
                            guard visit(&part, place, entry), entry.kind == .folder, !entry.isMountPoint else { return }
                            inside.append(Place(root: place.root, folder: place.folder + "/" + entry.name, level: place.level + 1))
                        }
                    }
                    queue.finish(adding: inside)
                }
                parts.withLock { $0.append(part) }
            }
        }
        return parts.withLock { $0 }
    }

    /// Folders still to read. It is done when it is empty and nobody can add to it anymore.
    private final class Queue: @unchecked Sendable {
        private let condition = NSCondition()
        private var waiting: [Place]
        private var reading = 0
        private var idle = 0

        init(_ places: [Place]) { waiting = places }

        func next() -> Place? {
            condition.lock()
            defer { condition.unlock() }
            while waiting.isEmpty, reading > 0 {
                idle += 1
                condition.wait()
                idle -= 1
            }
            guard let place = waiting.popLast() else { return nil }
            reading += 1
            return place
        }

        func finish(adding places: [Place]) {
            condition.lock()
            defer { condition.unlock() }
            reading -= 1
            waiting += places
            if idle > 0, !places.isEmpty || reading == 0 { condition.broadcast() }
        }
    }

    /// A folder that cannot be opened has no entries.
    private func read(_ path: String, _ body: (Entry) -> Void) {
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return }
        defer { close(folder) }
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = Bit.returned | Bit.name | Bit.type | Bit.modified | Bit.fileID
        wanted.dirattr = Bit.mountStatus
        wanted.fileattr = Bit.linkCount | Bit.allocated
        wanted.forkattr = Bit.privateSize
        while true {
            var count = getattrlistbulk(folder, &wanted, buffer, Self.bufferSize, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count < 0, wanted.forkattr != 0, errno == EINVAL || errno == ENOTSUP {
                // Not every disk knows private sizes.
                wanted.forkattr = 0
                count = getattrlistbulk(folder, &wanted, buffer, Self.bufferSize, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            }
            guard count > 0 else { return }
            var start = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                body(Self.entry(at: start))
                start += Int(start.loadUnaligned(as: UInt32.self))
            }
        }
    }

    private enum Bit {
        static let returned = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        static let name = attrgroup_t(ATTR_CMN_NAME)
        static let type = attrgroup_t(ATTR_CMN_OBJTYPE)
        static let modified = attrgroup_t(ATTR_CMN_MODTIME)
        static let fileID = attrgroup_t(ATTR_CMN_FILEID)
        static let mountStatus = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        static let linkCount = attrgroup_t(ATTR_FILE_LINKCOUNT)
        static let allocated = attrgroup_t(ATTR_FILE_ALLOCSIZE)
        static let privateSize = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
    }

    /// The fields follow each other in the order of their bits, and only those the disk gave.
    private static func entry(at start: UnsafeRawPointer) -> Entry {
        var entry = Entry()
        var field = start + MemoryLayout<UInt32>.size
        func take<Value>(_ type: Value.Type) -> Value {
            defer { field += MemoryLayout<Value>.size }
            return field.loadUnaligned(as: type)
        }
        let given = take(attribute_set_t.self)
        if given.commonattr & Bit.name != 0 {
            let place = field
            let name = take(attrreference_t.self)
            entry.name = String(cString: (place + Int(name.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
        }
        if given.commonattr & Bit.type != 0 {
            switch take(fsobj_type_t.self) {
            case VDIR.rawValue: entry.kind = .folder
            case VREG.rawValue: entry.kind = .file
            case VLNK.rawValue: entry.kind = .link
            case VSOCK.rawValue: entry.kind = .socket
            default: entry.kind = .other
            }
        }
        if given.commonattr & Bit.modified != 0 {
            let time = take(timespec.self)
            entry.modified = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
        }
        if given.commonattr & Bit.fileID != 0 { entry.fileID = take(UInt64.self) }
        if given.dirattr & Bit.mountStatus != 0 {
            entry.isMountPoint = take(UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
        }
        if given.fileattr & Bit.linkCount != 0 { entry.linkCount = Int(take(UInt32.self)) }
        if given.fileattr & Bit.allocated != 0 { entry.allocated = max(0, take(Int64.self)) }
        if given.forkattr & Bit.privateSize != 0 { entry.privateSize = max(0, take(Int64.self)) }
        return entry
    }
}
