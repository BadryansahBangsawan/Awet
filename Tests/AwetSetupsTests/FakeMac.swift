import AwetCore
import CoreGraphics
import Foundation
import Testing
@testable import AwetSetups

/// A Mac made of lists. Nothing here opens, quits or moves anything real.
final class FakeMac: AppControl, FileLooking, PageReading, WindowControl, Surveying, ProcessListing, EventSource, SetupClock, @unchecked Sendable {
    enum Launch { case works, neverReady, neverAnswers, fails }
    private let lock = NSRecursiveLock()
    private func locked<T>(_ work: () -> T) -> T { lock.withLock(work) }

    // Apps
    private var _apps: [RunningApp] = []
    private var _log: [String] = []
    private var nextPid: Int32 = 100
    var installed: [String: AppReference] = [:]
    var launches: [String: Launch] = [:]
    var cancelsQuit: Set<String> = []
    var usual: [String: String] = ["web": "test.browser", "terminal": "com.apple.Terminal", "file": "test.viewer"]
    /// Called right before a launch, to change the world in the middle of a switch.
    var duringLaunch: (@Sendable () -> Void)?
    var log: [String] { locked { _log } }
    func note(_ line: String) { locked { _log.append(line) } }

    @discardableResult func install(_ id: String, running: Bool = false, dock: Bool = true) -> AppReference {
        let app = AppReference(bundleID: id, name: id.split(separator: ".").last.map { $0.capitalized } ?? id, path: "/Applications/\(id).app")
        return locked {
            installed[id] = app
            if running { _apps.append(RunningApp(pid: nextPid, app: app, hasDockIcon: dock)); nextPid += 1 }
            return app
        }
    }
    func pid(_ id: String) -> Int32 { locked { _apps.first { $0.app.bundleID == id }?.pid ?? -1 } }
    func isOpen(_ id: String) -> Bool { pid(id) > 0 }

    func running() async -> [RunningApp] { locked { _apps } }
    func locate(_ app: AppReference) async -> URL? { locked { installed[app.bundleID]?.path.map { URL(fileURLWithPath: $0) } } }
    func describe(_ url: URL) async -> AppReference? { locked { installed.values.first { $0.path == url.path } } }
    func defaultApp(for kind: DefaultApp) async -> URL? {
        locked {
            let key = switch kind { case .web: "web"; case .terminal: "terminal"; case .file: "file" }
            return usual[key].flatMap { installed[$0]?.path }.map { URL(fileURLWithPath: $0) }
        }
    }
    func launch(_ app: URL) async throws -> Int32 {
        guard let found = await describe(app) else { throw CocoaError(.fileNoSuchFile) }
        locked { duringLaunch }?()
        note("launch \(found.bundleID)")
        switch locked({ launches[found.bundleID] ?? .works }) {
        case .fails: throw CocoaError(.executableNotLoadable)
        case .neverAnswers:
            while true { try? await Task.sleep(for: .seconds(60)) }
        case .works, .neverReady:
            return locked {
                _apps.append(RunningApp(pid: nextPid, app: found))
                nextPid += 1
                return nextPid - 1
            }
        }
    }
    func isReady(_ pid: Int32) async -> Bool { locked { _apps.first { $0.pid == pid }.map { launches[$0.app.bundleID] ?? .works != .neverReady } ?? false } }
    func isRunning(_ pid: Int32) async -> Bool { locked { _apps.contains { $0.pid == pid } } }
    func bringForward(_ pid: Int32) async { locked { _log.append("forward \(_apps.first { $0.pid == pid }?.app.bundleID ?? "?")") } }
    func quit(_ pid: Int32) async {
        locked {
            guard let app = _apps.first(where: { $0.pid == pid }) else { return }
            _log.append("quit \(app.app.bundleID)")
            if !cancelsQuit.contains(app.app.bundleID) { _apps.removeAll { $0.pid == pid } }
        }
    }
    func vanish(_ id: String) { locked { _apps.removeAll { $0.app.bundleID == id } } }
    func open(_ items: [URL], with app: URL?) async throws {
        note("open \(items.map(\.absoluteString).joined(separator: " "))")
    }
    /// What the terminal does with a script. The default takes the command like the real script.
    var terminal: @Sendable (URL) -> Bool = { script in
        try? FileManager.default.removeItem(at: script.deletingLastPathComponent().appendingPathComponent("command"))
        return true
    }
    var terminals: Set<String> = ["com.apple.Terminal"]
    /// Makes looking into other apps slow, in real seconds.
    var planDelay = 0.0
    func isTerminal(_ app: AppReference) async -> Bool {
        if planDelay > 0 { try? await Task.sleep(for: .seconds(planDelay)) }
        return locked { terminals.contains(app.bundleID) }
    }
    func run(script: URL, in terminal: URL) async throws -> Bool {
        note("script")
        return locked { self.terminal }(script)
    }

    // Files
    var paths: Set<String> = []
    var disksByName: Set<String> = []
    func exists(_ path: String) -> Bool { locked { path == "/Users/tes" || paths.contains(path) } }
    /// Paths that exist but are a program or an app, not a folder.
    var programs: Set<String> = []
    func isFolder(_ path: String) -> Bool { exists(path) && !locked { programs.contains(path) } }
    func diskNames() -> Set<String> { locked { disksByName } }

    // Pages
    var openTabs: [String: [String]] = [:]
    var folders: [String]?
    func tabs(of browser: AppReference, asking: Bool) async -> [String]? { locked { openTabs[browser.bundleID] } }
    func showTab(_ address: String, in browser: AppReference) async -> Bool {
        let has = locked { openTabs[browser.bundleID]?.contains(address) ?? false }
        if has { note("tab \(address)") }
        return has
    }
    func finderFolders(asking: Bool) async -> [String]? { locked { folders } }

    // Windows, by process, in order
    var frames: [Int32: [(title: String, frame: CGRect)]] = [:]
    func windows(of pid: Int32) async -> [WindowInfo] { locked { (frames[pid] ?? []).map { WindowInfo(title: $0.title, frame: $0.frame) } } }
    func move(_ window: WindowInfo, of pid: Int32, to frame: CGRect) async -> CGRect? {
        locked {
            guard let i = frames[pid]?.firstIndex(where: { $0.title == window.title }) else { return nil }
            frames[pid]?[i].frame = frame
            return frame
        }
    }

    // Surroundings
    var screens = [FakeMac.screen("utama", CGRect(x: 0, y: 0, width: 1440, height: 900), main: true, builtIn: true)]
    var drives: [DiskReference] = []
    var network = WiFiReading.hidden
    func displays() async -> [DisplayInfo] { locked { screens } }
    func disks() async -> [DiskReference] { locked { drives } }
    func wifi() async -> WiFiReading { locked { network } }
    static func screen(_ id: String, _ frame: CGRect, main: Bool = false, builtIn: Bool = false) -> DisplayInfo {
        DisplayInfo(
            reference: DisplayReference(id: id, name: id.capitalized), frame: frame,
            usable: CGRect(x: frame.minX, y: frame.minY + 25, width: frame.width, height: frame.height - 25), isMain: main, isBuiltIn: builtIn)
    }

    // Processes
    var table: [ProcessEntry]?
    /// Changes the list after the given number of looks.
    var later: (after: Int, table: [ProcessEntry])?
    private var looks = 0
    func processes() async -> [ProcessEntry]? {
        locked {
            looks += 1
            if let later, looks > later.after { return later.table }
            return table ?? _apps.map { ProcessEntry(pid: $0.pid, parent: 1, group: $0.pid, user: 501, terminal: nil, name: $0.app.name) }
        }
    }

    // Events and time
    private var stream: AsyncStream<MacEvent>.Continuation?
    @MainActor func events() -> AsyncStream<MacEvent> { AsyncStream { continuation in locked { stream = continuation } } }
    func send(_ event: MacEvent) { _ = locked { stream }?.yield(event) }
    private var _now = date("2026-12-22 08:00")
    private var _zone = TimeZone(identifier: "Asia/Jakarta")!
    private var waiting: [(Date, CheckedContinuation<Void, Never>)] = []
    var now: Date {
        get { locked { _now } }
        set {
            let due = locked {
                _now = newValue
                let due = waiting.filter { $0.0 <= newValue }
                waiting.removeAll { $0.0 <= newValue }
                return due
            }
            due.forEach { $0.1.resume() }
        }
    }
    var zone: TimeZone { get { locked { _zone } } set { locked { _zone = newValue } } }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
    /// Waiting costs a moment of real time and none of the fake one. Not less than this: 20 seconds are 200 looks, and
    /// real work that is slow on a busy Mac must be done before they are over.
    func sleep(_ seconds: Double) async {
        repeat { try? await Task.sleep(for: .milliseconds(10)) } while seconds == 10 && locked { holdsSettling } && !Task.isCancelled
    }
    /// Keeps the ten seconds after waking from passing.
    var holdsSettling = false
    func wait(until date: Date) async {
        await withCheckedContinuation { done in
            let passed = locked {
                if date <= _now { return true }
                waiting.append((date, done))
                return false
            }
            if passed { done.resume() }
        }
    }
}

func date(_ text: String, _ zone: String = "Asia/Jakarta") -> Date {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: zone)
    format.dateFormat = "yyyy-MM-dd HH:mm"
    return format.date(from: text)!
}

@MainActor
final class FakeMode: MacModeControl {
    var values = MacModeValues(chargeLimit: 90, chargeResume: 80, keepAwake: false, islandPages: [.music])
    var broken: Set<MacMode.Part> = []
    var onApply: (() -> Void)?
    private(set) var applied = 0
    func read() async -> MacModeValues { values }
    func apply(_ mode: MacMode) async -> Set<MacMode.Part> {
        onApply?()
        applied += 1
        if let limit = mode.chargeLimit, !broken.contains(.chargeLimit) { (values.chargeLimit, values.chargeResume) = (limit, limit - 10) }
        if let awake = mode.keepAwake { values.keepAwake = awake }
        if let pages = mode.islandPages { values.islandPages = pages }
        return broken.intersection(mode.parts)
    }
    func restore(_ old: MacModeValues, parts: Set<MacMode.Part>) async -> Set<MacMode.Part> {
        let parts = parts.subtracting(broken)
        if parts.contains(.chargeLimit) { (values.chargeLimit, values.chargeResume) = (old.chargeLimit, old.chargeResume) }
        if parts.contains(.keepAwake) { values.keepAwake = old.keepAwake }
        if parts.contains(.islandPages) { values.islandPages = old.islandPages }
        return broken
    }
}

@MainActor
final class FakeDesk: PermissionDesk {
    var onChange: (() -> Void)?
    var granted: Set<SetupPermission> = [.accessibility]
    var requests: [(SetupPermission, askedBefore: Bool)] = []
    func state(of permission: SetupPermission, askedBefore: Bool) -> PermissionState { granted.contains(permission) ? .granted : askedBefore ? .denied : .notAsked }
    func request(_ permission: SetupPermission, askedBefore: Bool) { requests.append((permission, askedBefore)) }
}

/// A service on a fake Mac with its own folder. `again()` is a new start of Awet on the same folder.
@MainActor
struct Bench {
    let mac = FakeMac(), mode = FakeMode(), desk = FakeDesk()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-setups-\(UUID().uuidString)")
    let service: LiveSetupService

    init() {
        for id in ["com.apple.finder", "com.awet.app"] { mac.install(id, running: true) }
        for id in ["test.browser", "test.viewer", "com.apple.Terminal", "test.editor", "test.chat", "test.music"] { mac.install(id) }
        service = Self.make(mac, mode, desk, folder)
    }
    func again() -> LiveSetupService { Self.make(mac, mode, desk, folder) }
    static func make(_ mac: FakeMac, _ mode: FakeMode, _ desk: FakeDesk, _ folder: URL) -> LiveSetupService {
        LiveSetupService(
            outside: Outside(
                apps: mac, files: mac, pages: mac, windows: mac, survey: mac, processes: mac, clock: mac, home: "/Users/tes", ownBundleID: "com.awet.app"),
            events: mac, desk: desk, mode: mode, folder: folder)
    }
    func sleepNow() async {
        mac.send(.willSleep)
        #expect(await eventually { !service.isAwake })
    }
    /// Until the Mac has settled and everything was looked at again.
    func wake() async {
        mac.send(.didWake)
        #expect(await eventually { service.isAwake })
        await service.settling?.value
    }
    func app(_ id: String) -> SetupItem { SetupItem(.app(mac.installed[id] ?? AppReference(bundleID: id, name: id))) }
    @discardableResult func save(_ name: String = "Ngoding", _ items: [SetupItem] = [], change: (inout WorkSetup) -> Void = { _ in }) -> WorkSetup {
        var setup = WorkSetup(name: name, items: items)
        change(&setup)
        service.save(setup)
        return setup
    }
    func open(_ setup: WorkSetup, _ answers: SwitchAnswers = SwitchAnswers()) async -> SetupReport? {
        guard let plan = await service.plan(for: setup.id) else { return nil }
        return await service.open(plan, answers: answers)
    }
    func clean() { try? FileManager.default.removeItem(at: folder) }
}

/// Waits for something that happens by itself, for at most three seconds.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<600 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
/// Long enough for something wrong to show itself.
func settle() async { try? await Task.sleep(for: .milliseconds(200)) }
