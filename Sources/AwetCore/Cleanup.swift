import Foundation
import Observation

/// Tiles in Bersihkan, in screen order.
public enum JunkKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case cache, project, developer, installer, aiTools, largeFiles, phoneBackup, mail
    public var id: String { rawValue }
    /// The user's own files: never ticked by default, never counted as junk.
    public var isPersonal: Bool { self == .largeFiles || self == .phoneBackup || self == .mail }
}

public enum RemovalMethod: String, Codable, Sendable { case permanent, trash }

public struct JunkItem: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// The app it belongs to, for its icon.
    public var bundleID: String?
    public var paths: [URL]
    /// Space that really comes back, clones excluded.
    public var bytes: Int64
    public var method: RemovalMethod
    public var suggested: Bool
    /// Why it is not ticked, or what happens after removal.
    public var note: String?
    /// On an external disk: it neither fills nor frees the disk of this Mac.
    public var isOnOtherDisk: Bool
    public init(
        id: String, name: String, bundleID: String? = nil, paths: [URL], bytes: Int64, method: RemovalMethod,
        suggested: Bool, note: String? = nil, isOnOtherDisk: Bool = false
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.paths = paths
        self.bytes = bytes
        self.method = method
        self.suggested = suggested
        self.note = note
        self.isOnOtherDisk = isOnOtherDisk
    }
}

/// A folder the user keeps projects in.
public struct ProjectFolder: Sendable, Equatable, Identifiable {
    public var path: String
    /// False while its disk is unplugged, or when the folder was moved away.
    public var isReachable: Bool
    public var id: String { path }
    public init(path: String, isReachable: Bool = true) {
        self.path = path
        self.isReachable = isReachable
    }
}

public enum ProjectFolderAnswer: Sendable, Equatable {
    case added
    /// It is on the list, or inside a folder that is.
    case alreadyListed
    /// The home folder, a system folder or everything at once.
    case tooBroad
}

public struct JunkGroup: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable { case waiting, scanning, ready, needsDiskAccess }
    public var kind: JunkKind
    public var state: State
    public var items: [JunkItem]
    public var id: JunkKind { kind }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public init(kind: JunkKind, state: State = .waiting, items: [JunkItem] = []) {
        self.kind = kind
        self.state = state
        self.items = items
    }
}

public struct DiskSpace: Sendable, Equatable {
    public var totalBytes: Int64
    public var freeBytes: Int64
    public init(totalBytes: Int64, freeBytes: Int64) {
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
    }
}

/// What lies in the Trash. It fills the disk until the Trash is emptied.
public struct TrashContent: Sendable, Equatable {
    public var bytes: Int64
    public var count: Int
    public init(bytes: Int64, count: Int) {
        self.bytes = bytes
        self.count = count
    }
}

public struct CleanResult: Sendable, Equatable {
    public struct Failure: Sendable, Equatable, Identifiable {
        public var id: String { path }
        public var path: String
        public var reason: String
        public init(path: String, reason: String) {
            self.path = path
            self.reason = reason
        }
    }
    public var freedBytes: Int64
    public var trashedBytes: Int64
    public var bytesByKind: [JunkKind: Int64]
    public var failures: [Failure]
    /// Where each trashed file went, so it can be put back.
    public var trashed: [URL: URL]
    public init(
        freedBytes: Int64 = 0, trashedBytes: Int64 = 0, bytesByKind: [JunkKind: Int64] = [:],
        failures: [Failure] = [], trashed: [URL: URL] = [:]
    ) {
        self.freedBytes = freedBytes
        self.trashedBytes = trashedBytes
        self.bytesByKind = bytesByKind
        self.failures = failures
        self.trashed = trashed
    }
}

public struct CleanRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    public var title: String
    public var freedBytes: Int64
    public var trashedBytes: Int64
    public init(id: UUID = UUID(), date: Date, title: String, freedBytes: Int64, trashedBytes: Int64) {
        self.id = id
        self.date = date
        self.title = title
        self.freedBytes = freedBytes
        self.trashedBytes = trashedBytes
    }
}

public struct CleanSchedule: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// 1 = Monday ... 7 = Sunday.
    public var weekday: Int
    public var minute: Int
    public init(enabled: Bool = false, weekday: Int = 7, minute: Int = 540) {
        self.enabled = enabled
        self.weekday = weekday
        self.minute = minute
    }
}

/// How the last weekly run that nobody watched went.
public struct ScheduledClean: Sendable, Equatable {
    public var date: Date
    public var freedBytes: Int64
    public var trashedBytes: Int64
    /// Things that could not be cleaned.
    public var failures: Int
    public init(date: Date, freedBytes: Int64 = 0, trashedBytes: Int64 = 0, failures: Int = 0) {
        self.date = date
        self.freedBytes = freedBytes
        self.trashedBytes = trashedBytes
        self.failures = failures
    }
}

@MainActor
public protocol CleanupService: AnyObject, Observable {
    var disk: DiskSpace { get }
    /// Always one group per `JunkKind`, in order, also while scanning.
    var groups: [JunkGroup] { get }
    /// False again once everything but the project folders is in; those can take a minute more on their own.
    var isScanning: Bool { get }
    var isCleaning: Bool { get }
    var lastScan: Date? { get }
    var hasDiskAccess: Bool { get }
    var history: [CleanRecord] { get }
    var excludedPaths: [String] { get }
    /// Where Awet looks for what projects leave behind.
    var projectFolders: [ProjectFolder] { get }
    var schedule: CleanSchedule { get }
    /// Since Awet was opened.
    var lastScheduledClean: ScheduledClean? { get }
    /// As of the last scan or `refreshTrash`. Nil when it was not read yet or cannot be read.
    var trash: TrashContent? { get }

    func scan() async
    func cancelScan()
    /// Removes only the items passed in. Checks every path again before it deletes.
    func clean(_ items: [JunkItem]) async -> CleanResult
    func putBack(_ result: CleanResult) async -> CleanResult
    func exclude(_ path: String)
    func include(_ path: String)
    /// Looks through the folder right away when there is a scan to add it to.
    func addProjectFolder(_ url: URL) -> ProjectFolderAnswer
    func removeProjectFolder(_ path: String)
    func setSchedule(_ schedule: CleanSchedule)
    func openDiskAccessSettings()
    func refreshDiskAccess()
    /// Reads the free space again, which is quick.
    func refreshDisk()
    func refreshTrash() async
    /// Deletes for good what `trash` counted, and nothing that came in later.
    func emptyTrash() async -> CleanResult
}

extension CleanupService {
    /// What the scan ticks by itself: the sum the cleaning room opens with, and the one every summary shows.
    public var suggestedJunk: [JunkItem] {
        groups.filter { !$0.kind.isPersonal }.flatMap(\.items).filter(\.suggested)
    }

    /// The part that may go without anyone looking through the list. Never a project: one in use would lose its packages.
    public var sweepableJunk: [JunkItem] {
        groups.filter { !$0.kind.isPersonal && $0.kind != .project }.flatMap(\.items).filter(\.suggested)
    }
}

public struct DuplicateSet: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bytesEach: Int64
    public var files: [URL]
    /// The copy that always stays.
    public var keep: URL
    public init(id: String, name: String, bytesEach: Int64, files: [URL], keep: URL) {
        self.id = id
        self.name = name
        self.bytesEach = bytesEach
        self.files = files
        self.keep = keep
    }
}

public struct SpaceNode: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case system, apps, photos, video, music, documents, folder, other }
    public var id: String { url.path }
    public var url: URL
    public var name: String
    public var bytes: Int64
    public var kind: Kind
    public var canOpen: Bool
    public init(url: URL, name: String, bytes: Int64, kind: Kind, canOpen: Bool) {
        self.url = url
        self.name = name
        self.bytes = bytes
        self.kind = kind
        self.canOpen = canOpen
    }
}

public enum Loadable<Value: Sendable>: Sendable {
    case idle
    case loading(progress: Double?)
    case ready(Value)
    case failed(String)
    public var value: Value? { if case .ready(let v) = self { v } else { nil } }
}

@MainActor
public protocol DuplicateService: AnyObject, Observable {
    var files: Loadable<[DuplicateSet]> { get }
    var photos: Loadable<[DuplicateSet]> { get }
    /// The photo scan stopped at its limit, so there are photos it did not look at.
    var photosAreLimited: Bool { get }
    func scanFiles() async
    func scanPhotos() async
    func cancel()
    /// `kept` holds the copy that stays of each set, as chosen on screen. Refused: a copy in `kept`, and the last copy of a set.
    func trash(_ urls: [URL], keeping kept: Set<URL>) async -> CleanResult
}

@MainActor
public protocol SpaceMapService: AnyObject, Observable {
    var root: URL { get }
    var nodes: Loadable<[SpaceNode]> { get }
    func open(_ url: URL) async
    func reveal(_ url: URL)
}
