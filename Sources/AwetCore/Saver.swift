import Foundation
import Observation

/// An app on the list of apps that run slowly while the Mac is on battery.
public struct SaverApp: Sendable, Equatable, Identifiable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var url: URL?
    public var isOn: Bool
    public var isRunning: Bool
    /// Its share of all cores, 0...1. 0 when not running or not measured yet.
    public var cpu: Double
    public init(bundleID: String, name: String, url: URL? = nil, isOn: Bool = false, isRunning: Bool = false, cpu: Double = 0) {
        self.bundleID = bundleID
        self.name = name
        self.url = url
        self.isOn = isOn
        self.isRunning = isRunning
        self.cpu = cpu
    }
}

/// An app that can be put on the list.
public struct SaverChoice: Sendable, Equatable, Identifiable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var url: URL?
    public var isRunning: Bool
    public init(bundleID: String, name: String, url: URL? = nil, isRunning: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.url = url
        self.isRunning = isRunning
    }
}

/// Runs chosen apps in macOS's background mode while the Mac is on battery.
@MainActor
public protocol SaverService: AnyObject, Observable {
    /// In the order they were added.
    var apps: [SaverApp] { get }
    var lastError: String? { get }
    /// Reads which listed apps run and how much they use. Takes about a second.
    func refresh() async
    /// Running apps first, then installed ones. Never Awet, Finder or a system process, and nothing already listed.
    func choices() async -> [SaverChoice]
    /// Added switched off: nothing is slowed until the user switches it on.
    func add(_ choice: SaverChoice)
    func set(_ bundleID: String, on: Bool)
    func remove(_ bundleID: String)
}
