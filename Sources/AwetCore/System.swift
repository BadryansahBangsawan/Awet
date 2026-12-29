import Foundation
import Observation

public struct SystemVitals: Sendable, Equatable {
    /// 0...1
    public var cpu: Double
    public var gpu: Double?
    public var memoryUsedBytes: Int64
    public var memoryTotalBytes: Int64
    /// The battery's, not the chip's.
    public var temperatureC: Double?
    public var chip: ChipTemperature?
    public var systemWatts: Double?
    public init(
        cpu: Double, gpu: Double? = nil, memoryUsedBytes: Int64, memoryTotalBytes: Int64, temperatureC: Double? = nil,
        systemWatts: Double? = nil, chip: ChipTemperature? = nil
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.temperatureC = temperatureC
        self.chip = chip
        self.systemWatts = systemWatts
    }
}

public struct ProcessUse: Sendable, Equatable, Identifiable {
    public var id: String { bundleID ?? name }
    public var name: String
    public var bundleID: String?
    public var bundleURL: URL?
    public var memoryBytes: Int64
    public var cpu: Double
    public init(name: String, bundleID: String? = nil, bundleURL: URL? = nil, memoryBytes: Int64, cpu: Double) {
        self.name = name
        self.bundleID = bundleID
        self.bundleURL = bundleURL
        self.memoryBytes = memoryBytes
        self.cpu = cpu
    }
}

public struct LoginItem: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bundleID: String?
    public var url: URL?
    public var enabled: Bool
    /// False when only System Settings can change it.
    public var canToggle: Bool
    public init(id: String, name: String, bundleID: String? = nil, url: URL? = nil, enabled: Bool, canToggle: Bool) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.enabled = enabled
        self.canToggle = canToggle
    }
}

public enum LoginItemChange: Sendable, Equatable {
    case done
    /// macOS lets Awet ask System Events only after the user agreed.
    case needsPermission
    /// The app brings its own starter, which only System Settings can switch.
    case onlyInSettings
    case failed
}

/// The apps macOS opens at login, in the list the user sees in System Settings.
public protocol LoginItemControl: Sendable {
    /// Paths of the apps that open at login. Needs no permission. nil when macOS keeps the list in a way Awet does not know.
    func openingAtLogin() async -> Set<String>?
    /// Asks for the permission when it was never asked.
    func set(_ on: Bool, app: URL) async -> LoginItemChange
}

public struct ProtectionCheck: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable { case firewall, macOSUpdate, fileVault, systemIntegrity, diskAccess, appPermissions }
    public enum State: Sendable, Equatable { case good, attention, unknown }
    public var id: Kind { kind }
    public var kind: Kind
    public var state: State
    /// Short fact such as "macOS 26.7.5". Empty when there is none.
    public var detail: String
    public init(kind: Kind, state: State, detail: String = "") {
        self.kind = kind
        self.state = state
        self.detail = detail
    }
}

@MainActor
public protocol SystemService: AnyObject, Observable {
    var vitals: SystemVitals? { get }
    var topProcesses: [ProcessUse] { get }
    var loginItems: [LoginItem] { get }
    var snapshotCount: Int { get }
    var protection: [ProtectionCheck] { get }
    /// Readers run only while someone holds a token. Release it to stop them.
    func startVitals() -> AnyObject
    func refreshProcesses() async
    func refreshLoginItems() async
    func setLoginItem(_ id: String, enabled: Bool) async -> LoginItemChange
    func refreshProtection() async
    /// Counts the local snapshots again, without the other protection checks.
    func refreshSnapshots() async
    /// Opens the System Settings pane that fixes the check.
    func fix(_ kind: ProtectionCheck.Kind)
    func deleteSnapshots() async -> Bool
    func openAppleFeature(_ id: String)
}
