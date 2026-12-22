import AwetCore
import CoreGraphics
import Foundation

// Everything the engine needs from the Mac. The real versions sit next to this file, the fakes in the tests.

struct RunningApp: Sendable, Equatable {
    var pid: Int32
    var app: AppReference
    /// False for menu bar apps and background helpers.
    var hasDockIcon = true
}

enum DefaultApp: Sendable, Equatable { case web, terminal, file(URL) }

protocol AppControl: Sendable {
    func running() async -> [RunningApp]
    /// Where the app is installed. nil when it is not.
    func locate(_ app: AppReference) async -> URL?
    func describe(_ url: URL) async -> AppReference?
    func defaultApp(for kind: DefaultApp) async -> URL?
    /// Starts the app, or finds it when it already runs. Returns its process id.
    func launch(_ app: URL) async throws -> Int32
    /// False while the app is still starting.
    func isReady(_ pid: Int32) async -> Bool
    func isRunning(_ pid: Int32) async -> Bool
    func bringForward(_ pid: Int32) async
    /// Asks the app to quit, like Command-Q. Never forces it.
    func quit(_ pid: Int32) async
    func open(_ items: [URL], with app: URL?) async throws
    /// The app says of itself that it runs shell scripts.
    func isTerminal(_ app: AppReference) async -> Bool
    /// False when the app has no way to be handed a script.
    func run(script: URL, in terminal: URL) async throws -> Bool
}

protocol FileLooking: Sendable {
    func exists(_ path: String) -> Bool
    /// A real folder: not a file, not an app or another bundle, also not through a link.
    func isFolder(_ path: String) -> Bool
    /// The connected disks under /Volumes, by name.
    func diskNames() -> Set<String>
}

/// Reads and picks things inside other apps. nil means the app does not allow it.
protocol PageReading: Sendable {
    func tabs(of browser: AppReference, asking: Bool) async -> [String]?
    /// Brings an open tab with this address to the front. False when there is none, or the browser does not allow it.
    func showTab(_ address: String, in browser: AppReference) async -> Bool
    func finderFolders(asking: Bool) async -> [String]?
}

struct DisplayInfo: Sendable, Equatable {
    var reference: DisplayReference
    /// Global points, top left origin, like the window frames.
    var frame: CGRect
    /// Without menu bar and Dock.
    var usable: CGRect
    var isMain: Bool
    var isBuiltIn: Bool
}

struct WindowInfo: Sendable, Equatable {
    var title: String
    var frame: CGRect
    var handle: WindowHandle?
}

protocol WindowControl: Sendable {
    /// Ordinary windows only: no panels, minimised or full screen ones.
    func windows(of pid: Int32) async -> [WindowInfo]
    /// Returns the frame the window has afterwards.
    func move(_ window: WindowInfo, of pid: Int32, to frame: CGRect) async -> CGRect?
}

enum WiFiReading: Sendable, Equatable {
    /// macOS hides the name without the Location permission.
    case hidden
    case off
    case network(String)
}

protocol Surveying: Sendable {
    func displays() async -> [DisplayInfo]
    func disks() async -> [DiskReference]
    func wifi() async -> WiFiReading
}

enum MacEvent: Sendable, Equatable { case willSleep, didWake, clockChanged, displays, disks, wifi }

protocol EventSource: Sendable {
    @MainActor func events() -> AsyncStream<MacEvent>
}

@MainActor
protocol PermissionDesk: AnyObject {
    func state(of permission: SetupPermission, askedBefore: Bool) -> PermissionState
    func request(_ permission: SetupPermission, askedBefore: Bool)
    /// Called when the user answers a macOS question.
    var onChange: (() -> Void)? { get set }
}

protocol SetupClock: Sendable {
    var now: Date { get }
    var calendar: Calendar { get }
    func sleep(_ seconds: Double) async
    /// Returns at that moment or earlier; the caller checks the time again.
    func wait(until date: Date) async
}

struct SystemClock: SetupClock {
    var now: Date { Date() }
    var calendar: Calendar {
        // The cached time zone does not follow a change while the app runs.
        TimeZone.ReferenceType.resetSystemTimeZone()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
    func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    func wait(until date: Date) async {
        // Not too long, in case the clock was set by hand.
        await sleep(min(max(1, date.timeIntervalSince(now)), 900))
    }
}

struct Outside: Sendable {
    var apps: any AppControl
    var files: any FileLooking
    var pages: any PageReading
    var windows: any WindowControl
    var survey: any Surveying
    var processes: any ProcessListing
    var clock: any SetupClock
    var home: String
    var ownBundleID: String
}
