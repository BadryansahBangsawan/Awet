import Foundation
import Observation

public struct AppInfo: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public var url: URL
    public var bundleID: String
    public var name: String
    public var version: String
    /// nil until measured.
    public var appBytes: Int64?
    public var cacheBytes: Int64?
    public var dataBytes: Int64?
    public var lastOpened: Date?
    public var opensAtLogin: Bool?
    public var isProtected: Bool
    public init(
        url: URL, bundleID: String, name: String, version: String, appBytes: Int64? = nil, cacheBytes: Int64? = nil,
        dataBytes: Int64? = nil, lastOpened: Date? = nil, opensAtLogin: Bool? = nil, isProtected: Bool = false
    ) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.appBytes = appBytes
        self.cacheBytes = cacheBytes
        self.dataBytes = dataBytes
        self.lastOpened = lastOpened
        self.opensAtLogin = opensAtLogin
        self.isProtected = isProtected
    }
    public var totalBytes: Int64? { appBytes.map { $0 + (cacheBytes ?? 0) + (dataBytes ?? 0) } }
}

/// Soil layers on the uninstall screen.
public enum RootLayer: Int, Sendable, CaseIterable { case surface, deep, root }

public enum LeftoverKind: String, Sendable, CaseIterable {
    case app, cache, login, settings, background, permissions, receipt, systemExtension, shared, userFiles, unclear
}

public struct Leftover: Sendable, Equatable, Identifiable {
    /// Why Awet thinks this belongs to the app.
    public enum Ownership: Sendable, Equatable {
        case proven(String)
        case sharedWith([String])
        case usersOwn
        case unclear
    }
    public var id: String
    public var kind: LeftoverKind
    public var layer: RootLayer
    public var paths: [URL]
    public var bytes: Int64
    /// For things without a size: jobs, permissions, receipts.
    public var count: Int
    public var ownership: Ownership
    public init(
        id: String, kind: LeftoverKind, layer: RootLayer, paths: [URL], bytes: Int64, count: Int = 1,
        ownership: Ownership
    ) {
        self.id = id
        self.kind = kind
        self.layer = layer
        self.paths = paths
        self.bytes = bytes
        self.count = count
        self.ownership = ownership
    }
    public var tickedByDefault: Bool { if case .proven = ownership { true } else { false } }
}

public struct UninstallPlan: Sendable, Equatable {
    public var app: AppInfo
    public var leftovers: [Leftover]
    public init(app: AppInfo, leftovers: [Leftover]) {
        self.app = app
        self.leftovers = leftovers
    }
}

public struct UninstallResult: Sendable, Equatable {
    public var removed: [Leftover]
    /// Found by the second scan. Zero is only ever shown when this is empty.
    public var remaining: [Leftover]
    public var failures: [CleanResult.Failure]
    public var trashed: [URL: URL]
    public init(
        removed: [Leftover], remaining: [Leftover], failures: [CleanResult.Failure] = [], trashed: [URL: URL] = [:]
    ) {
        self.removed = removed
        self.remaining = remaining
        self.failures = failures
        self.trashed = trashed
    }
}

public struct OrphanGroup: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bundleID: String?
    public var leftovers: [Leftover]
    public var suggested: Bool
    public var bytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }
    public init(id: String, name: String, bundleID: String? = nil, leftovers: [Leftover], suggested: Bool) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.leftovers = leftovers
        self.suggested = suggested
    }
}

public struct AppUpdate: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable { case available, downloading(Double), installing, done, failed(String) }
    public var id: String { app.id }
    public var app: AppInfo
    public var newVersion: String
    public var fromAppStore: Bool
    public var state: State
    public init(app: AppInfo, newVersion: String, fromAppStore: Bool, state: State = .available) {
        self.app = app
        self.newVersion = newVersion
        self.fromAppStore = fromAppStore
        self.state = state
    }
}

@MainActor
public protocol AppsService: AnyObject, Observable {
    var apps: Loadable<[AppInfo]> { get }
    var orphans: Loadable<[OrphanGroup]> { get }
    var updates: Loadable<[AppUpdate]> { get }
    /// Set when Finder's "Hapus pakai Awet" opened the app.
    var requestedUninstall: URL? { get set }

    func loadApps() async
    func measure(_ app: AppInfo) async
    func plan(for app: AppInfo) async -> UninstallPlan
    func uninstall(_ plan: UninstallPlan, only ids: Set<String>) async -> UninstallResult
    /// `trashed` of the answer holds what could not come back, `failures` says why. Both empty: everything is back.
    func putBack(_ result: UninstallResult) async -> CleanResult
    func clearCache(of app: AppInfo) async -> CleanResult
    func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> LoginItemChange
    func scanOrphans() async
    func remove(_ orphans: [OrphanGroup]) async -> CleanResult
    func checkUpdates() async
    func update(_ ids: [String]) async
    func openAppStore()
}
