import AwetCore
import Foundation

// The seams between the service and the Mac. Tests replace them with fakes.

package struct VolumeSnapshot: Sendable, Equatable {
    package var bsdName: String
    package var name: String
    package var mountPath: String?
    package var isAPFS: Bool
    /// Stays the same when macOS gives the disk another BSD name.
    package var uuid: String?
    package init(bsdName: String, name: String, mountPath: String?, isAPFS: Bool = true, uuid: String? = nil) {
        self.bsdName = bsdName
        self.name = name
        self.mountPath = mountPath
        self.isAPFS = isAPFS
        self.uuid = uuid
    }
    func isSameVolume(as other: VolumeSnapshot) -> Bool {
        uuid == other.uuid && name == other.name && (uuid != nil || bsdName == other.bsdName)
    }
}

/// The write counter of one physical disk. It starts at 0 when the disk is attached.
package struct DiskCounter: Sendable, Equatable {
    /// Changes every time the disk is attached.
    package var entry: UInt64
    package var written: Int64
    package init(entry: UInt64, written: Int64) {
        self.entry = entry
        self.written = written
    }
}

package struct DiskSnapshot: Sendable, Equatable {
    package var id: String
    /// Physical whole disk, for eject.
    package var bsdName: String
    package var name: String
    package var isInternal: Bool
    package var isUSB: Bool
    package var volumes: [VolumeSnapshot]
    package var totalBytes: Int64
    package var freeBytes: Int64?
    package var counter: DiskCounter?
    package init(
        id: String, bsdName: String, name: String, isInternal: Bool, isUSB: Bool = false, volumes: [VolumeSnapshot] = [],
        totalBytes: Int64 = 0, freeBytes: Int64? = nil, counter: DiskCounter? = nil
    ) {
        self.id = id
        self.bsdName = bsdName
        self.name = name
        self.isInternal = isInternal
        self.isUSB = isUSB
        self.volumes = volumes
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.counter = counter
    }
}

@MainActor
package protocol DiskSource: AnyObject {
    /// Calls `changed` on every arrival, departure, mount and unmount. No polling.
    func start(changed: @escaping @MainActor () -> Void)
    func stop()
    /// The disks known from those events, with fresh free space and counters.
    func disks() -> [DiskSnapshot]
}

/// Unmount, eject and mount, always the normal kind. Each returns nil on success, else macOS's reason.
@MainActor
package protocol DiskOperating: AnyObject {
    func unmount(_ bsdName: String) async -> String?
    func eject(_ bsdName: String) async -> String?
    func mount(_ bsdName: String) async -> String?
}

/// The app a process belongs to.
package struct AppOwner: Sendable, Equatable {
    package var id: String
    package var name: String
    package var bundleID: String?
    package var bundleURL: URL?
    package init(id: String, name: String, bundleID: String? = nil, bundleURL: URL? = nil) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.bundleURL = bundleURL
    }
}

package struct ProcessSample: Sendable, Equatable {
    package var pid: Int32
    /// Same clock as `ProcessTable.takenAt`; tells a reused pid apart.
    package var start: UInt64
    package var written: Int64
    package var owner: AppOwner
    package init(pid: Int32, start: UInt64, written: Int64, owner: AppOwner) {
        self.pid = pid
        self.start = start
        self.written = written
        self.owner = owner
    }
}

package struct ProcessTable: Sendable, Equatable {
    package var takenAt: UInt64
    package var processes: [ProcessSample]
    package init(takenAt: UInt64, processes: [ProcessSample]) {
        self.takenAt = takenAt
        self.processes = processes
    }
}

package protocol ProcessSource: Sendable {
    func sample() async -> ProcessTable
}

package protocol HealthSource: Sendable {
    /// The raw 512-byte NVMe SMART report of the internal disk, nil when it cannot be read.
    func report() async -> Data?
}

package struct BootInfo: Sendable, Equatable {
    package var session: String
    package var date: Date
    package init(session: String, date: Date) {
        self.session = session
        self.date = date
    }
}

package protocol MachineSource: Sendable {
    func boot() -> BootInfo
    /// Bytes swapped out since boot.
    func swappedBytes() -> Int64?
}

package protocol HolderSource: Sendable {
    /// Apps with a file open on any of these mount points.
    func holders(_ mountPaths: [String]) async -> [AppOwner]
}

@MainActor
package protocol AppControl: AnyObject {
    func canQuit(_ bundleID: String) -> Bool
    func quit(_ bundleID: String) -> Bool
}

@MainActor
package protocol SleepSource: AnyObject {
    /// The Mac does not sleep before `willSleep` returns (the system allows about 30 seconds).
    func start(willSleep: @escaping @MainActor () async -> Void, didWake: @escaping @MainActor () async -> Void)
    func stop()
}

package protocol TrimSource: Sendable {
    /// Kernel log lines about APFS in this window; nil when the log cannot be read.
    func lines(from: Date, to: Date) async -> [String]?
}
