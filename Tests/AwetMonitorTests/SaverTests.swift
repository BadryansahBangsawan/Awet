import AwetCore
import Foundation
import Testing
@testable import AwetMonitor

@MainActor
private final class FakeSaverMac: SaverMac {
    final class Token {
        private let end: () -> Void
        init(_ end: @escaping () -> Void) { self.end = end }
        deinit { end() }
    }

    let ownPID: Int32 = 500
    let ownUID: UInt32 = 501
    var list: [SaverProcess] = []
    var running: [SaverRunningApp] = []
    var installed: [SaverRunningApp] = []
    var front: SaverRunningApp?
    var battery = true
    var slow = Set<Int32>()
    var touched: [(pid: Int32, on: Bool)] = []
    var refuses = Set<Int32>()
    var looks = 0
    var startOverride: [Int32: ProcessStart] = [:]
    var power: (@MainActor () -> Void)?
    var apps: (@MainActor () -> Void)?
    var tick: (@MainActor () -> Void)?
    var interval: TimeInterval = 0
    var beforeSet: (() -> Void)?

    var watching: Int { [power != nil, apps != nil, tick != nil].filter { $0 }.count }

    func processes() -> [SaverProcess] {
        looks += 1
        return list
    }
    func startTime(of pid: Int32) -> ProcessStart? { startOverride[pid] ?? list.first { $0.pid == pid }?.start }
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool {
        beforeSet?()
        guard !refuses.contains(pid) else { return false }
        touched.append((pid, on))
        if on { slow.insert(pid) } else { slow.remove(pid) }
        return true
    }
    func cpuSeconds(of pid: Int32) -> Double { 0 }
    func runningApps() -> [SaverRunningApp] { running }
    func installedApps() async -> [SaverRunningApp] { installed }
    func frontApp() -> SaverRunningApp? { front }
    func onBattery() -> Bool { battery }
    func watchPower(_ changed: @escaping @MainActor () -> Void) -> AnyObject {
        power = changed
        return Token { [weak self] in MainActor.assumeIsolated { self?.power = nil } }
    }
    func watchApps(_ changed: @escaping @MainActor () -> Void) -> AnyObject {
        apps = changed
        return Token { [weak self] in MainActor.assumeIsolated { self?.apps = nil } }
    }
    func every(_ seconds: TimeInterval, _ tick: @escaping @MainActor () -> Void) -> AnyObject {
        interval = seconds
        self.tick = tick
        return Token { [weak self] in MainActor.assumeIsolated { self?.tick = nil } }
    }

    func spawn(_ pid: Int32, parent: Int32 = 1, path: String, uid: UInt32 = 501, responsible: Int32? = nil, born: UInt64 = 1) {
        list.removeAll { $0.pid == pid }
        list.append(SaverProcess(
            pid: pid, parent: parent, uid: uid, start: ProcessStart(seconds: born, microseconds: 0), path: path,
            responsible: responsible ?? pid))
    }

    /// An app with its main process.
    @discardableResult
    func launch(_ name: String, pid: Int32, id: String? = nil, path: String? = nil) -> SaverRunningApp {
        let path = path ?? "/Applications/\(name).app"
        let app = SaverRunningApp(bundleID: id ?? "test.\(name.lowercased())", name: name, path: path, pid: pid, isRegular: true)
        running.append(app)
        spawn(pid, path: "\(path)/Contents/MacOS/\(name)")
        return app
    }
}

@MainActor
private final class Rig {
    /// The app holds its service; one that is dropped stops watching.
    private var kept: [LiveSaverService] = []
    let mac = FakeSaverMac()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-saver-\(UUID().uuidString)")
    let defaults: UserDefaults = MemoryDefaults()

    func service(listing apps: [SaverRunningApp] = [], start: Bool = true) -> LiveSaverService {
        let service = LiveSaverService(folder: folder, defaults: defaults, mac: mac)
        for app in apps {
            service.add(SaverChoice(bundleID: app.bundleID, name: app.name, url: URL(fileURLWithPath: app.path)))
        }
        if start { service.start() }
        kept.append(service)
        return service
    }

    var noted: [Int32] { SaverLedger(file: folder.appendingPathComponent("saver-slowed.json")).load().map(\.pid).sorted() }
}

@MainActor
struct SaverTests {
    // MARK: settings

    @Test func startsEmptyAndAnAddedAppIsSlowedAtOnce() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service()
        #expect(service.apps.isEmpty)
        service.add(SaverChoice(bundleID: chrome.bundleID, name: "Chrome"))
        #expect(service.apps.map(\.isOn) == [true])
        #expect(rig.mac.slow == [10])
    }

    @Test func theListIsKeptPerBundleIDWithItsName() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        _ = rig.service(listing: [chrome])
        let again = rig.service(start: false)
        #expect(again.apps.map(\.bundleID) == [chrome.bundleID])
        #expect(again.apps.map(\.name) == ["Chrome"])
        #expect(again.apps.map(\.isOn) == [true])
    }

    // MARK: helpers

    @Test func anAppCountsWithItsHelpers() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        rig.mac.spawn(11, path: "/Applications/Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        rig.mac.spawn(12, parent: 10, path: "/opt/tool")
        rig.mac.spawn(13, path: "/System/Library/Frameworks/WebKit.framework/XPCServices/Web.xpc/Contents/MacOS/Web", responsible: 10)
        rig.mac.spawn(99, path: "/opt/other")
        _ = rig.service(listing: [chrome])
        #expect(rig.mac.slow == [10, 11, 12, 13])
    }

    @Test func aHelperThatStartsLaterIsFoundByTheSlowLook() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        _ = rig.service(listing: [chrome])
        rig.mac.spawn(14, parent: 10, path: "/Applications/Chrome.app/Contents/MacOS/Renderer")
        rig.mac.tick?()
        #expect(rig.mac.slow.contains(14))
        #expect(rig.mac.interval >= 30)
    }

    @Test func anAppStartedLaterIsSlowedWhenItStarts() {
        let rig = Rig()
        let chrome = SaverRunningApp(bundleID: "test.chrome", name: "Chrome", path: "/Applications/Chrome.app", pid: 10, isRegular: true)
        _ = rig.service(listing: [chrome])
        #expect(rig.mac.tick == nil, "no listed app runs, so no look")
        rig.mac.launch("Chrome", pid: 10)
        rig.mac.apps?()
        #expect(rig.mac.slow == [10])
        #expect(rig.mac.tick != nil)
        rig.mac.running = []
        rig.mac.list = []
        rig.mac.apps?()
        #expect(rig.mac.tick == nil)
    }

    // MARK: nothing runs when there is nothing to do

    @Test func nothingIsWatchedWithAnEmptyListOrAllOff() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service(start: false)
        service.add(SaverChoice(bundleID: chrome.bundleID, name: "Chrome"))
        service.set(chrome.bundleID, on: false)
        service.start()
        #expect(rig.mac.watching == 0)
        #expect(rig.mac.looks == 0)
    }

    @Test func onTheChargerOnlyTheChargerIsWatched() {
        let rig = Rig()
        rig.mac.battery = false
        let chrome = rig.mac.launch("Chrome", pid: 10)
        _ = rig.service(listing: [chrome])
        #expect(rig.mac.power != nil)
        #expect(rig.mac.apps == nil)
        #expect(rig.mac.tick == nil)
        #expect(rig.mac.looks == 0)
        #expect(rig.mac.touched.isEmpty)
    }

    @Test func pluggingInRestoresAndUnpluggingSlowsAgain() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        _ = rig.service(listing: [chrome])
        rig.mac.battery = false
        rig.mac.power?()
        #expect(rig.mac.slow.isEmpty)
        #expect(rig.mac.apps == nil && rig.mac.tick == nil)
        #expect(rig.noted.isEmpty)
        rig.mac.battery = true
        rig.mac.power?()
        #expect(rig.mac.slow == [10])
    }

    @Test func switchingOffRestores() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service(listing: [chrome])
        service.set(chrome.bundleID, on: false)
        #expect(rig.mac.slow.isEmpty)
        #expect(rig.mac.watching == 0)
    }

    @Test func removingFromTheListRestores() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let discord = rig.mac.launch("Discord", pid: 20)
        let service = rig.service(listing: [chrome, discord])
        service.remove(chrome.bundleID)
        #expect(rig.mac.slow == [20])
        #expect(rig.noted == [20])
    }

    @Test func quittingRestoresAtOnce() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service(listing: [chrome])
        service.stop()
        #expect(rig.mac.slow.isEmpty)
        #expect(rig.noted.isEmpty)
        #expect(rig.mac.watching == 0)
    }

    /// Seen on the Mac: a child born while its parent is slowed stays slow when only the parent is restored.
    @Test func restoringCoversChildrenBornWhileSlowed() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service(listing: [chrome])
        rig.mac.spawn(15, parent: 10, path: "/opt/tool")
        rig.mac.slow.insert(15)
        service.stop()
        #expect(rig.mac.slow.isEmpty)
    }

    // MARK: the app in front

    @Test func theAppInFrontRunsNormallyAndSlowsAgainBehind() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        rig.mac.spawn(11, parent: 10, path: "/Applications/Chrome.app/Contents/MacOS/Helper")
        let notes = rig.mac.launch("Notes", pid: 30)
        _ = rig.service(listing: [chrome])
        #expect(rig.mac.slow == [10, 11])
        rig.mac.front = chrome
        rig.mac.apps?()
        #expect(rig.mac.slow.isEmpty)
        rig.mac.front = notes
        rig.mac.apps?()
        #expect(rig.mac.slow == [10, 11])
    }

    // MARK: never touched

    @Test func awetSystemAndOtherUsersAreNeverTouched() async {
        let rig = Rig()
        let finder = rig.mac.launch("Finder", pid: 40, id: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app")
        let awet = rig.mac.launch("Awet", pid: 500, id: "com.awet.app")
        let terminal = rig.mac.launch("Terminal", pid: 50)
        rig.mac.spawn(51, parent: 50, path: "/usr/bin/sudo", uid: 0)
        rig.mac.spawn(500, parent: 50, path: "/Applications/Awet.app/Contents/MacOS/Awet")
        rig.mac.spawn(52, parent: 500, path: "/bin/sleep")
        rig.mac.spawn(53, parent: 50, path: "/usr/libexec/daemon")
        let service = rig.service(listing: [finder, awet, terminal])
        #expect(service.apps.map(\.name) == ["Terminal"])
        #expect(rig.mac.slow == [50])
        rig.mac.installed = [finder, awet]
        let offered = await service.choices()
        #expect(offered.isEmpty)
    }

    /// Run from a shell during development, Awet is not among the running apps.
    @Test func awetStartedByAListedAppIsNotSlowedWithIt() {
        let rig = Rig()
        let terminal = rig.mac.launch("Terminal", pid: 50)
        rig.mac.spawn(500, parent: 50, path: "/build/Awet")
        rig.mac.spawn(52, parent: 500, path: "/bin/sleep")
        _ = rig.service(listing: [terminal])
        #expect(rig.mac.slow == [50])
    }

    @Test func anAppStartedByAListedOneIsItsOwnApp() {
        let rig = Rig()
        let terminal = rig.mac.launch("Terminal", pid: 50)
        rig.mac.launch("Game", pid: 60)
        rig.mac.spawn(60, parent: 50, path: "/Applications/Game.app/Contents/MacOS/Game")
        _ = rig.service(listing: [terminal])
        #expect(rig.mac.slow == [50])
    }

    @Test func aReusedNumberIsNeverTouched() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        rig.mac.spawn(11, parent: 10, path: "/opt/tool")
        let service = rig.service(listing: [chrome])
        // Helper 11 is gone and another program has its number.
        rig.mac.spawn(11, path: "/opt/stranger", born: 2)
        rig.mac.touched = []
        service.stop()
        #expect(!rig.mac.touched.contains { $0.pid == 11 })
        #expect(rig.noted.isEmpty)
    }

    @Test func aNumberReusedBetweenTheLookAndTheCallIsNotTouched() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        rig.mac.startOverride[10] = ProcessStart(seconds: 9, microseconds: 0)
        _ = rig.service(listing: [chrome])
        #expect(rig.mac.touched.isEmpty)
        #expect(rig.noted.isEmpty)
    }

    // MARK: after a crash

    @Test func processesAreNotedBeforeTheyAreSlowed() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        var notedAtTheCall: [Int32] = []
        rig.mac.beforeSet = { notedAtTheCall = rig.noted }
        _ = rig.service(listing: [chrome])
        #expect(notedAtTheCall == [10])
    }

    @Test func theNextStartPutsBackWhatAKilledAwetLeft() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        _ = rig.service(listing: [chrome])
        rig.mac.spawn(16, parent: 10, path: "/opt/tool")
        rig.mac.slow.insert(16)
        // Killed: no stop(). The next run finds the Mac on the charger.
        rig.mac.battery = false
        _ = rig.service()
        #expect(rig.mac.slow.isEmpty)
        #expect(rig.noted.isEmpty)
    }

    @Test func nothingIsSlowedWhenItCannotBeNoted() throws {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        // A file where the folder should be.
        try Data().write(to: rig.folder)
        let service = rig.service(listing: [chrome])
        #expect(rig.mac.slow.isEmpty)
        #expect(service.lastError != nil)
    }

    @Test func aProcessThatCannotBeRestoredStaysNoted() {
        let rig = Rig()
        let chrome = rig.mac.launch("Chrome", pid: 10)
        let service = rig.service(listing: [chrome])
        rig.mac.refuses = [10]
        service.stop()
        #expect(rig.noted == [10])
    }
}

/// The real calls, on a process this test starts itself.
@MainActor
struct SaverRealProcessTests {
    /// macOS holds a slowed process at 4 or below. A normal one has 31 and less after some work: 16 was seen.
    fileprivate func isSlowed(_ pid: Int32) async throws -> Bool { try #require(await Int(priority(of: pid))) <= 4 }

    private func priority(of pid: Int32) async throws -> String {
        let ps = Process()
        let output = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "pri=", "-p", "\(pid)"]
        ps.standardOutput = output
        try ps.run()
        await ps.waitForEnd()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func slowsAndRestoresAProcess() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }
        let pid = sleeper.processIdentifier
        let mac = LiveSaverMac()
        let found = try #require(mac.processes().first { $0.pid == pid })
        #expect(found.parent == mac.ownPID)
        #expect(mac.startTime(of: pid) == found.start)
        #expect(try await !isSlowed(pid))
        #expect(mac.setBackground(pid, true))
        #expect(try await isSlowed(pid))
        #expect(mac.setBackground(pid, false))
        #expect(try await !isSlowed(pid))
    }
}

/// The real process list and the real calls, with the apps and the power source made up, so only this test's shell
/// and its children can ever be in reach.
@MainActor
private final class OwnProcessesMac: SaverMac {
    let real = LiveSaverMac()
    var app: SaverRunningApp?
    var ownPID: Int32 { Int32.max }
    var ownUID: UInt32 { real.ownUID }
    func processes() -> [SaverProcess] { real.processes() }
    func startTime(of pid: Int32) -> ProcessStart? { real.startTime(of: pid) }
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool { real.setBackground(pid, on) }
    func cpuSeconds(of pid: Int32) -> Double { real.cpuSeconds(of: pid) }
    func runningApps() -> [SaverRunningApp] { app.map { [$0] } ?? [] }
    func installedApps() async -> [SaverRunningApp] { [] }
    func frontApp() -> SaverRunningApp? { nil }
    func onBattery() -> Bool { true }
    func watchPower(_ changed: @escaping @MainActor () -> Void) -> AnyObject { NSObject() }
    func watchApps(_ changed: @escaping @MainActor () -> Void) -> AnyObject { NSObject() }
    func every(_ seconds: TimeInterval, _ tick: @escaping @MainActor () -> Void) -> AnyObject { NSObject() }
}

extension SaverRealProcessTests {
    @Test func theServiceSlowsAShellAndRestoresTheChildItBoreMeanwhile() async throws {
        let shell = Process()
        let input = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // They live longer than the longest wait below, and are ended at the end.
        // One child now, one when told: the second is born while the shell is slowed.
        shell.arguments = ["-c", "/bin/sleep 600 & read line; /bin/sleep 600 & wait"]
        shell.standardInput = input
        try shell.run()
        let mac = OwnProcessesMac()
        var children: [Int32] = []
        defer {
            children.forEach { kill($0, SIGTERM) }
            shell.terminate()
        }
        // A slowed shell gets no processor while a busy Mac has other work, so only a hang should end the wait.
        func waitForChildren(_ count: Int) async throws {
            let deadline = ContinuousClock.now + .seconds(120)
            while children.count < count, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                children = mac.processes().filter { $0.parent == shell.processIdentifier }.map(\.pid)
            }
            try #require(children.count == count)
        }
        try await waitForChildren(1)
        #expect(try await !isSlowed(shell.processIdentifier))
        mac.app = SaverRunningApp(
            bundleID: "test.shell", name: "Shell", path: "/nonexistent/Shell.app", pid: shell.processIdentifier, isRegular: true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-saver-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = LiveSaverService(folder: folder, defaults: MemoryDefaults(), mac: mac)
        service.add(SaverChoice(bundleID: "test.shell", name: "Shell"))
        service.start()
        let first = children[0]
        #expect(try await isSlowed(shell.processIdentifier))
        #expect(try await isSlowed(first))

        input.fileHandleForWriting.write(Data("go\n".utf8))
        try await waitForChildren(2)
        let late = try #require(children.first { $0 != first })
        #expect(try await isSlowed(late), "born slowed")

        service.stop()
        for pid in [shell.processIdentifier, first, late] {
            #expect(try await !isSlowed(pid))
        }
    }

    /// The calls that only read, and the watches, on the real Mac.
    @Test func readsAppsAndPower() async {
        let mac = LiveSaverMac()
        let installed = await mac.installedApps()
        #expect(!installed.isEmpty)
        #expect(installed.allSatisfy { !$0.bundleID.isEmpty && $0.path.hasSuffix(".app") })
        _ = mac.onBattery()
        _ = mac.watchPower {}
        _ = mac.watchApps {}
        _ = mac.every(30) {}
    }
}
