import CoreGraphics
import Foundation
import Observation

/// What macOS lets the user decide about Awet. The battery helper is no permission of macOS and lives in `BatteryService`.
public enum MacPermission: String, Sendable, CaseIterable, Identifiable {
    case disk, accessibility, automation, notifications, calendar, camera, screen, location
    public var id: String { rawValue }
}

@MainActor
public protocol PermissionService: AnyObject, Observable {
    /// Empty until the first `refresh`.
    var states: [MacPermission: PermissionState] { get }
    /// The one that waits for the user now, in a question of macOS or in System Settings.
    var asking: MacPermission? { get }
    /// macOS already says yes, but only to a copy of Awet that starts now.
    var needsReopen: Bool { get }
    func refresh() async
    /// Returns when it was answered, given in System Settings, skipped, or left alone for three minutes. Asking for the
    /// one that is already waiting opens its list in System Settings; asking for another one takes its place.
    func ask(_ permission: MacPermission) async
    func skip()
    func reopen()
}

extension AppServices {
    /// Asks, then tells every service that reads the answer by itself, so no other page keeps saying no.
    public func askPermission(_ permission: MacPermission) async {
        await permissions.ask(permission)
        await tellPermissions()
    }

    /// For a page that shows permissions, when it appears and when Awet comes back to the front.
    public func refreshPermissions() async {
        await permissions.refresh()
        await tellPermissions()
    }

    /// The one button for a missing disk access: it is asked for, or Awet starts again when that is all it needs.
    public func askDisk() async {
        if diskNeedsReopen { permissions.reopen() } else { await askPermission(.disk) }
    }

    public var diskNeedsReopen: Bool { permissions.needsReopen && permissions.states[.disk] == .granted && !cleanup.hasDiskAccess }

    private func tellPermissions() async {
        cleanup.refreshDiskAccess()
        setups.refreshPermissions()
        let known = system.protection.first { $0.kind == .diskAccess }?.state
        if let known, (known == .good) != cleanup.hasDiskAccess { await system.refreshProtection() }
    }
}

/// macOS does not tell whether it already asked for these: disk, accessibility and screen. Kept in Awet's settings, which
/// "Copot Awet" removes.
public struct AskedPermissions {
    private static let key = "permissions.asked"
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var names: [String] { defaults.object(forKey: Self.key) as? [String] ?? [] }
    public func contains(_ permission: MacPermission) -> Bool { names.contains(permission.rawValue) }
    public func insert(_ permission: MacPermission) {
        if !contains(permission) { defaults.set(names + [permission.rawValue], forKey: Self.key) }
    }
}

public enum FullDiskAccess {
    /// The one file that opens with full disk access and never without it. Safari's and Mail's folders can also be
    /// readable through a smaller permission.
    public static let proof = "/Library/Application Support/com.apple.TCC/TCC.db"
    public enum Answer: Sendable { case given, denied, unknown }

    /// Really reads: only that makes macOS list Awet in System Settings.
    public static func answer(proof: String = proof) -> Answer {
        guard FileManager.default.fileExists(atPath: proof) else { return .unknown }
        guard let file = FileHandle(forReadingAtPath: proof) else { return .denied }
        defer { try? file.close() }
        return (try? file.read(upToCount: 1)) == nil ? .denied : .given
    }
}

public enum ScreenRecording {
    /// Keeps the answer it had when Awet started.
    public static var isAllowedHere: Bool { CGPreflightScreenCaptureAccess() }

    /// A new process gets the answer of this moment, and `screencapture` is one too.
    public static func isAllowedNow() async -> Bool {
        if isAllowedHere { return true }
        let script = """
            ObjC.import("CoreGraphics"); ObjC.bindFunction("CGPreflightScreenCaptureAccess", ["bool", []]);
            $.CGPreflightScreenCaptureAccess()
            """
        guard case .ok(let answer) = await AppScript.run(script, language: "JavaScript") else { return false }
        return answer.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    /// macOS shows its question only once; after that this does nothing.
    public static func request(asked: AskedPermissions = AskedPermissions()) {
        asked.insert(.screen)
        CGRequestScreenCaptureAccess()
    }
}
