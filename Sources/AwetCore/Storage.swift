import Foundation
import Observation

/// What the internal SSD says about itself (NVMe SMART). All numbers are the drive's own, since it was made.
public struct SSDHealth: Sendable, Equatable {
    /// The maker's estimate of life used, 0 and up. It may pass 100.
    public var percentUsed: Int
    /// Spare blocks left, 0...100.
    public var sparePercent: Int
    /// Below this spare the drive itself calls it critical.
    public var spareThresholdPercent: Int
    /// nil when the drive reports no temperature.
    public var temperatureC: Double?
    public var bytesWritten: Int64
    public var unsafeShutdowns: Int
    public var mediaErrors: Int
    public var powerOnHours: Int
    /// The drive raised one of its own warning flags.
    public var criticalWarning: Bool
    /// Life used above 80 %.
    public var isWorn: Bool { percentUsed > 80 }

    public init(
        percentUsed: Int, sparePercent: Int = 100, spareThresholdPercent: Int = 10, temperatureC: Double? = nil, bytesWritten: Int64 = 0,
        unsafeShutdowns: Int = 0, mediaErrors: Int = 0, powerOnHours: Int = 0, criticalWarning: Bool = false
    ) {
        self.percentUsed = percentUsed
        self.sparePercent = sparePercent
        self.spareThresholdPercent = spareThresholdPercent
        self.temperatureC = temperatureC
        self.bytesWritten = bytesWritten
        self.unsafeShutdowns = unsafeShutdowns
        self.mediaErrors = mediaErrors
        self.powerOnHours = powerOnHours
        self.criticalWarning = criticalWarning
    }
}

public enum DiskHealth: Sendable, Equatable {
    case known(SSDHealth)
    /// A USB drive: macOS cannot read its health. Never show an estimate.
    case unreadableOverUSB
    /// Not USB, but the drive gave no report or a broken one.
    case unreadable
}

/// Whether macOS trimmed an external SSD at its last mount.
public enum TrimState: String, Sendable, Equatable, Codable { case yes, no, unknown }

/// One physical disk, not one volume.
public struct StorageDisk: Sendable, Equatable, Identifiable {
    /// Stays the same when the disk is unplugged and returns. The internal disk is `internalID`.
    public var id: String
    public static let internalID = "internal"
    /// Volume name.
    public var name: String
    public var isInternal: Bool
    public var totalBytes: Int64
    /// nil when no volume of the disk is mounted.
    public var freeBytes: Int64?
    public var health: DiskHealth
    /// Bytes written today (local day) as far as Awet has seen; 0 on the first reading.
    public var writtenToday: Int64
    /// nil means no budget.
    public var dailyBudgetBytes: Int64?
    /// nil for the internal disk, which is not asked.
    public var trim: TrimState?
    /// False when every volume is unmounted but the disk is still plugged in.
    public var isMounted: Bool
    public var isOverBudget: Bool { dailyBudgetBytes.map { writtenToday > $0 } ?? false }
    public var isLowOnSpace: Bool { freeBytes.map { totalBytes > 0 && Double($0) < Double(totalBytes) * 0.1 } ?? false }

    public init(
        id: String, name: String, isInternal: Bool, totalBytes: Int64, freeBytes: Int64?, health: DiskHealth, writtenToday: Int64 = 0,
        dailyBudgetBytes: Int64? = nil, trim: TrimState? = nil, isMounted: Bool = true
    ) {
        self.id = id
        self.name = name
        self.isInternal = isInternal
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.health = health
        self.writtenToday = writtenToday
        self.dailyBudgetBytes = dailyBudgetBytes
        self.trim = trim
        self.isMounted = isMounted
    }
}

/// Bytes one app wrote in one day. Approximate ("sekitar"): a process that lives shorter than one reading is missed.
/// The number covers all disks together; macOS does not say which disk a process wrote to.
public struct AppWrite: Sendable, Equatable, Identifiable {
    /// `systemID` for the row holding everything no app accounts for.
    public var id: String
    public static let systemID = "system"
    public var name: String
    /// nil for command line tools and the system row.
    public var bundleID: String?
    public var bundleURL: URL?
    public var bytes: Int64
    /// "Biarkan app ini": never gets an unusual-writing notice.
    public var isIgnored: Bool
    /// A running app that "Tutup app" can ask to quit.
    public var canQuit: Bool
    public var isSystem: Bool { id == Self.systemID }

    public init(
        id: String, name: String, bundleID: String? = nil, bundleURL: URL? = nil, bytes: Int64, isIgnored: Bool = false,
        canQuit: Bool = false
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.bundleURL = bundleURL
        self.bytes = bytes
        self.isIgnored = isIgnored
        self.canQuit = canQuit
    }
}

/// An estimate of how much of the writing since the Mac started came from full memory.
public struct SwapShare: Sendable, Equatable {
    public var swappedBytes: Int64
    public var writtenBytes: Int64
    public var since: Date
    /// 0...1
    public var share: Double { writtenBytes > 0 ? min(1, Double(swappedBytes) / Double(writtenBytes)) : 0 }
    public init(swappedBytes: Int64, writtenBytes: Int64, since: Date) {
        self.swappedBytes = swappedBytes
        self.writtenBytes = writtenBytes
        self.since = since
    }
}

public struct StorageDay: Sendable, Equatable, Identifiable {
    public var id: Date { date }
    /// Start of the day in the current time zone.
    public var date: Date
    /// Bytes written by disk id.
    public var disks: [String: Int64]
    /// Largest first, the system row included.
    public var apps: [AppWrite]
    public init(date: Date, disks: [String: Int64], apps: [AppWrite] = []) {
        self.date = date
        self.disks = disks
        self.apps = apps
    }
}

public struct DiskHolder: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bundleID: String?
    public var canQuit: Bool
    public init(id: String, name: String, bundleID: String? = nil, canQuit: Bool = false) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.canQuit = canQuit
    }
}

/// The last eject asked for. It outlives the disk, so "safe to unplug" can still be shown.
public struct Ejection: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case working
        /// Nothing was unmounted; these apps have files open.
        case inUse([DiskHolder])
        case ejected
        /// macOS's own reason.
        case refused(String)
    }
    public var diskID: String
    public var diskName: String
    public var state: State
    public init(diskID: String, diskName: String, state: State) {
        self.diskID = diskID
        self.diskName = diskName
        self.state = state
    }
}

/// Something worth a notification. The text is ready for the screen.
public struct StorageNotice: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case budget = "storage.budget"
        case unusualWriting = "storage.unusual"
        case lowSpace = "storage.lowSpace"
        case keptMounted = "storage.sleepBusy"
        case remountFailed = "storage.remount"
    }
    public var kind: Kind
    /// Disk id, or app id for unusual writing.
    public var subject: String
    public var title: String
    public var body: String
    public init(kind: Kind, subject: String, title: String, body: String) {
        self.kind = kind
        self.subject = subject
        self.title = title
        self.body = body
    }
}

@MainActor
public protocol StorageService: AnyObject, Observable {
    /// Off: nothing is read, watched or written.
    var isOn: Bool { get }
    /// False until the first reading; `disks` and `appsToday` are empty then.
    var hasRead: Bool { get }
    /// Internal first, then external disks in the order they arrived.
    var disks: [StorageDisk] { get }
    /// Largest first, the system row included. Empty on the first day until something was written.
    var appsToday: [AppWrite] { get }
    /// nil until read, or when the internal disk's counter is not available.
    var swapShare: SwapShare? { get }
    /// Up to 90 days, oldest first, today last. One entry only on the first day.
    var history: [StorageDay] { get }
    /// False without the Awet helper: system processes are only part of the "Sistem" row. Always false today.
    var readsSystemProcesses: Bool { get }
    var ejectBeforeSleep: Bool { get }
    /// Apps the user chose to leave alone.
    var ignoredApps: [AppWrite] { get }
    /// nil when no eject was asked for, or after `dismissEjection()`.
    var ejection: Ejection? { get }
    /// Set once by the app; called for each notification to show.
    var onNotice: (@MainActor (StorageNotice) -> Void)? { get set }

    func setOn(_ on: Bool)
    /// While someone holds a token the readers run every 5 seconds instead of every 60.
    func watch() -> AnyObject
    func setDailyBudget(_ bytes: Int64?, disk: String)
    func setEjectBeforeSleep(_ on: Bool)
    func setIgnored(_ appID: String, _ ignored: Bool)
    /// A normal quit, never forced. False when the app is not running or cannot be asked.
    func quit(_ appID: String) -> Bool
    /// Result arrives in `ejection`. Never forced.
    func eject(_ diskID: String) async
    func dismissEjection()
}
