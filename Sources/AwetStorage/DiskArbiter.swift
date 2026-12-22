import AwetCore
import DiskArbitration
import Foundation
import IOKit
import IOKit.storage

/// Disks and their volumes, told by DiskArbitration. Also does the unmount, eject and mount.
@MainActor
final class DiskArbiter: DiskSource, DiskOperating {
    /// A new one each start, so callbacks are never registered twice.
    private var session: DASession?
    /// Many callbacks arrive together; `changed` is called once for them.
    private var telling = false
    private var capacity: [String: (read: Date, total: Int64, free: Int64?)] = [:]
    /// Volumes and media by BSD name.
    private var known: [String: DADisk] = [:]
    private var changed: (@MainActor () -> Void)?
    private var list = DiskList()

    func start(changed: @escaping @MainActor () -> Void) {
        stop()
        session = DASessionCreate(kCFAllocatorDefault)
        guard let session else { return }
        self.changed = changed
        let context = Unmanaged.passUnretained(self).toOpaque()
        // All callbacks arrive on the main queue.
        DARegisterDiskAppearedCallback(session, nil, { disk, context in
            DiskArbiter.handle(disk, context) { $0.known[$1] = disk }
        }, context)
        DARegisterDiskDisappearedCallback(session, nil, { disk, context in
            DiskArbiter.handle(disk, context) { $0.known[$1] = nil }
        }, context)
        DARegisterDiskDescriptionChangedCallback(session, nil, kDADiskDescriptionWatchVolumePath.takeUnretainedValue() as CFArray, { disk, _, context in
            DiskArbiter.handle(disk, context) { $0.known[$1] = disk }
        }, context)
        DASessionSetDispatchQueue(session, .main)
    }

    private nonisolated static func handle(
        _ disk: DADisk, _ context: UnsafeMutableRawPointer?, _ update: @MainActor (DiskArbiter, String) -> Void
    ) {
        guard let context, let name = DADiskGetBSDName(disk).map({ String(cString: $0) }) else { return }
        MainActor.assumeIsolated {
            let arbiter = Unmanaged<DiskArbiter>.fromOpaque(context).takeUnretainedValue()
            update(arbiter, name)
            arbiter.tell()
        }
    }

    private func tell() {
        guard !telling else { return }
        telling = true
        Task { @MainActor in
            telling = false
            // A mount or unmount changes what is free.
            capacity = [:]
            changed?()
        }
    }

    func stop() {
        // Dropping the queue ends the callbacks.
        if let session { DASessionSetDispatchQueue(session, nil) }
        session = nil
        changed = nil
        known = [:]
    }

    /// The physical disk under a volume: the first block storage driver above it in the registry.
    private struct Physical {
        var entry: UInt64
        var bsdName: String
        var written: Int64?
        var size: Int64
    }

    private static func physical(_ disk: DADisk) -> Physical? {
        var current = DADiskCopyIOMedia(disk)
        var child: io_service_t = 0
        defer {
            if child != 0 { IOObjectRelease(child) }
            if current != 0 { IOObjectRelease(current) }
        }
        while current != 0 {
            if IOObjectConformsTo(current, kIOBlockStorageDriverClass) != 0 {
                var entry: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(current, &entry)
                let statistics = property(current, kIOBlockStorageDriverStatisticsKey) as? [String: Any]
                let written = (statistics?[kIOBlockStorageDriverStatisticsBytesWrittenKey] as? NSNumber)?.int64Value
                guard child != 0, let name = property(child, kIOBSDNameKey) as? String else { return nil }
                return Physical(entry: entry, bsdName: name, written: written, size: (property(child, kIOMediaSizeKey) as? NSNumber)?.int64Value ?? 0)
            }
            var parent: io_service_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            if child != 0 { IOObjectRelease(child) }
            child = current
            current = parent
        }
        return nil
    }

    private static func property(_ entry: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    func disks() -> [DiskSnapshot] {
        var found: [String: DiskSnapshot] = [:]
        func uuid(_ description: [CFString: Any]) -> String? {
            guard let value = description[kDADiskDescriptionVolumeUUIDKey].map({ $0 as CFTypeRef }), CFGetTypeID(value) == CFUUIDGetTypeID() else { return nil }
            return CFUUIDCreateString(nil, (value as! CFUUID)) as String
        }
        for (name, disk) in known.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            guard let description = DADiskCopyDescription(disk) as? [CFString: Any],
                description[kDADiskDescriptionVolumeNetworkKey] as? Bool != true,
                // Disk images are files, not SSDs.
                description[kDADiskDescriptionDeviceProtocolKey] as? String != "Virtual Interface",
                let physical = Self.physical(disk) else { continue }
            // A card in the built-in reader is "internal" too, but it comes out.
            let isInternal = description[kDADiskDescriptionDeviceInternalKey] as? Bool == true
                && description[kDADiskDescriptionMediaRemovableKey] as? Bool != true
                && description[kDADiskDescriptionDeviceProtocolKey] as? String != "Secure Digital"
            let key = physical.bsdName
            var snapshot = found[key] ?? DiskSnapshot(
                id: "", bsdName: key, name: "", isInternal: isInternal,
                isUSB: description[kDADiskDescriptionDeviceProtocolKey] as? String == "USB", totalBytes: physical.size,
                counter: physical.written.map { DiskCounter(entry: physical.entry, written: $0) })
            defer { found[key] = snapshot }
            guard let volume = description[kDADiskDescriptionVolumeNameKey] as? String,
                description[kDADiskDescriptionVolumeMountableKey] as? Bool == true, volume != "EFI" else { continue }
            let url = description[kDADiskDescriptionVolumePathKey] as? URL
            let kind = description[kDADiskDescriptionVolumeKindKey] as? String
            snapshot.volumes.append(VolumeSnapshot(bsdName: name, name: volume, mountPath: url?.path, isAPFS: kind == "apfs", uuid: uuid(description)))
            if snapshot.id.isEmpty, let id = uuid(description) { (snapshot.id, snapshot.name) = (id, volume) }
        }
        var result: [DiskSnapshot] = []
        // A second built-in disk (Fusion, Mac Pro) is left out: it must never be offered for eject.
        for var snapshot in found.values.sorted(by: { $0.bsdName.localizedStandardCompare($1.bsdName) == .orderedAscending }) {
            if snapshot.isInternal {
                if result.contains(where: \.isInternal) { continue }
                snapshot.id = StorageDisk.internalID
                snapshot.name = Self.internalName()
                measure(&snapshot, path: "/System/Volumes/Data")
            } else {
                // A disk with nothing macOS can mount has nothing to show or eject.
                guard !snapshot.volumes.isEmpty else { continue }
                if snapshot.name.isEmpty { snapshot.name = snapshot.volumes[0].name }
                if snapshot.id.isEmpty { snapshot.id = "name:\(snapshot.name):\(snapshot.totalBytes)" }
                if let path = snapshot.volumes.compactMap(\.mountPath).first { measure(&snapshot, path: path) }
            }
            result.append(snapshot)
        }
        return list.arrange(result)
    }

    private static func internalName() -> String {
        let url = URL(fileURLWithPath: "/")
        return (try? url.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "Macintosh HD"
    }

    /// Free and total of the file system, which for APFS is the whole container.
    /// Kept for a minute: asking for purgeable space is not free.
    private func measure(_ snapshot: inout DiskSnapshot, path: String) {
        if let known = capacity[path], Date().timeIntervalSince(known.read) < 60 {
            snapshot.totalBytes = known.total
            snapshot.freeBytes = known.free
            return
        }
        var url = URL(fileURLWithPath: path)
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        guard let total = values?.volumeTotalCapacity else { return }
        // "Important usage" counts purgeable space as free, as Finder does; it is 0 where it is not supported.
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        snapshot.totalBytes = Int64(total)
        snapshot.freeBytes = important > 0 ? important : values?.volumeAvailableCapacity.map(Int64.init)
        capacity[path] = (Date(), snapshot.totalBytes, snapshot.freeBytes)
    }

    // MARK: - Operations

    private enum Operation { case unmount, eject, mount }

    private final class Answer {
        let continuation: CheckedContinuation<String?, Never>
        init(_ continuation: CheckedContinuation<String?, Never>) { self.continuation = continuation }
        static func take(_ context: UnsafeMutableRawPointer?, _ dissenter: DADissenter?) {
            guard let context else { return }
            Unmanaged<Answer>.fromOpaque(context).takeRetainedValue().continuation.resume(returning: dissenter.map(DiskArbiter.reason))
        }
    }

    func unmount(_ bsdName: String) async -> String? { await run(.unmount, bsdName) }
    func eject(_ bsdName: String) async -> String? { await run(.eject, bsdName) }
    func mount(_ bsdName: String) async -> String? { await run(.mount, bsdName) }

    private func run(_ operation: Operation, _ bsdName: String) async -> String? {
        // A session of its own, so it works before `start` and after `stop`.
        guard let session = DASessionCreate(kCFAllocatorDefault),
            let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsdName) else { return t("Disknya udah nggak ada.") }
        DASessionSetDispatchQueue(session, .main)
        defer { DASessionSetDispatchQueue(session, nil) }
        return await withCheckedContinuation { continuation in
            let context = Unmanaged.passRetained(Answer(continuation)).toOpaque()
            // Default options only: never forced.
            switch operation {
            case .unmount:
                DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionDefault), { _, no, context in Answer.take(context, no) }, context)
            case .eject:
                DADiskEject(disk, DADiskEjectOptions(kDADiskEjectOptionDefault), { _, no, context in Answer.take(context, no) }, context)
            case .mount:
                DADiskMount(disk, nil, DADiskMountOptions(kDADiskMountOptionDefault), { _, no, context in Answer.take(context, no) }, context)
            }
        }
    }

    /// macOS's own words when it gives any, else what its status code means.
    nonisolated static func reason(_ dissenter: DADissenter) -> String {
        if let text = DADissenterGetStatusString(dissenter) as String?, !text.isEmpty { return text }
        return reason(status: DADissenterGetStatus(dissenter))
    }

    nonisolated static func reason(status: DAReturn) -> String {
        let code = UInt32(bitPattern: status)
        return switch code {
        case 0xF8DA_0002, 0x0000_C010: t("macOS bilang disknya masih dipakai.")
        case 0xF8DA_0004: t("macOS bilang disknya lagi dipegang proses lain.")
        case 0xF8DA_0008, 0xF8DA_0009: t("macOS nggak ngizinin.")
        default: t("macOS nolak (kode %@).", String(format: "0x%08X", code))
        }
    }
}

/// The disks in a steady order, each with a name of its own. A disk and its copy share a volume UUID.
struct DiskList {
    private var order: [String] = []
    /// By attachment. A disk keeps its name until it is unplugged, also when its double leaves first.
    private var given: [String: (id: String, name: String)] = [:]

    mutating func arrange(_ found: [DiskSnapshot]) -> [DiskSnapshot] {
        func attachment(_ disk: DiskSnapshot) -> String { disk.counter.map { String($0.entry) } ?? disk.bsdName }
        var result = found, names: [String: (id: String, name: String)] = [:]
        for disk in found {
            if let known = given[attachment(disk)], known.id == disk.id { names[attachment(disk)] = known }
        }
        for i in result.indices {
            let id = result[i].id, key = attachment(result[i])
            let isFree = !names.values.contains { $0.name == id }
            let name = names[key]?.name ?? (isFree ? id : "\(id)/\(key)")
            names[key] = (id, name)
            result[i].id = name
        }
        given = names
        order = order.filter { id in result.contains { $0.id == id } }
        order += result.map(\.id).filter { !order.contains($0) }.sorted()
        return order.compactMap { id in result.first { $0.id == id } }
    }
}
