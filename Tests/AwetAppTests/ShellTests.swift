import AppKit
import AwetCore
import AwetScreens
import Foundation
import Observation
import Testing
@testable import AwetApp

@MainActor
struct StatusIconTests {
    private func status(_ level: Double, _ phase: ChargePhase) -> BatteryStatus {
        BatteryStatus(reading: Demo.reading(level: level, watts: 20), phase: phase)
    }

    @Test func drawsAgainOnlyForANewLevelOrMark() {
        var warmer = status(64, .charging(to: 80))
        warmer.reading.temperatureC = 39
        warmer.reading.currentMA = 100
        #expect(StatusIconState(status(64, .charging(to: 80))) == StatusIconState(warmer))
        #expect(StatusIconState(status(65, .charging(to: 80))) != StatusIconState(warmer))
        #expect(StatusIconState(status(64, .holding(at: 80))) != StatusIconState(warmer))
    }

    @Test func showsTheRealLevelAndNothingWhenUnreadable() {
        #expect(StatusIconState(status(64, .holding(at: 80))).title(showsPercent: true) == "64%")
        #expect(StatusIconState(status(64, .holding(at: 80))).title(showsPercent: false) == "")
        #expect(StatusIconState(status(64, .unreadable)).title(showsPercent: true) == "")
        #expect(StatusIconState(nil).level == nil)
        #expect(StatusIconState(status(64, .stillCharging)).mark == .trouble)
    }

    @Test func theImageIsATemplateThatFitsTheMenuBar() {
        let image = StatusIconImage.make(StatusIconState(status(64, .charging(to: 80))))
        #expect(image.isTemplate)
        #expect(image.size.height <= 18)
    }
}

@MainActor
struct LaunchTests {
    @Test func onlyALoginStartHidesTheWindow() {
        #expect(!LaunchRules.showsWindow(atLogin: true))
        #expect(LaunchRules.showsWindow(atLogin: false))
    }

    @Test func theOlderCopyStays() {
        let now = Date()
        let old = LaunchRules.Instance(pid: 500, launched: now)
        let new = LaunchRules.Instance(pid: 100, launched: now.addingTimeInterval(1))
        #expect(LaunchRules.yields(new, to: [old, new]))
        #expect(!LaunchRules.yields(old, to: [old, new]))
        let twin = LaunchRules.Instance(pid: 101, launched: new.launched)
        #expect(LaunchRules.yields(twin, to: [new]) != LaunchRules.yields(new, to: [twin]))
    }

    @Test func theFinderServiceTakesOnlyAnAppThatExists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Contoh.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("palsu.app")
        try Data().write(to: file)
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let missing = root.appendingPathComponent("Hilang.app")
        #expect(UninstallServiceProvider.app(in: [folder, file, missing]) == nil)
        #expect(UninstallServiceProvider.app(in: [folder, app])?.lastPathComponent == "Contoh.app")
    }

    /// "Buka Bersihkan", the junk button of the panel and "Lihat dulu" must not reopen Duplikat or Riwayat.
    @Test func aRoomNamedFromOutsideOpensOnThePageThatIsMeant() {
        #expect(CompanionTarget("cleanup").page == "clean")
        #expect(CompanionTarget("battery").page == "now")
        #expect(CompanionTarget("mac").page == "performance")
        #expect(CompanionTarget("summary").page == nil)
        #expect(NoticeKind.update.place.page == "update")
    }

    @Test func closingThePanelTellsTheBatteryTheNewsWasSeen() {
        let battery = SeenBattery()
        var services = Demo.services()
        services.battery = battery
        let item = StatusItemController(services: services, defaults: MemoryDefaults(), content: { _ in NSViewController() }) { _ in }
        item.popoverDidClose(Notification(name: NSPopover.didCloseNotification))
        #expect(battery.dismissals == 1)
    }

    @Test func theCompanionAsksForARoomOrTheMascotPicker() {
        #expect(CompanionTarget("battery").room == .battery)
        #expect(CompanionTarget("mascot").room == .settings)
        #expect(CompanionTarget("mascot").request == "mascot")
        #expect(CompanionTarget("setup:report") == CompanionTarget("setup:report"))
        #expect(CompanionTarget("setup:report").room == .setup)
        let files = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/Kerja pagi.awetsetup")]
        #expect(CompanionTarget(setupFile: files)?.request == "import./tmp/Kerja pagi.awetsetup")
        #expect(CompanionTarget(setupFile: [files[0]]) == nil)
    }
}

@MainActor
struct NotificationWatcherTests {
    private final class FakeSender: NoticeSender {
        var asked = 0
        var sent: [NoticeKind] = []
        func requestPermission() { asked += 1 }
        func send(_ notice: Notice) { sent.append(notice.kind) }
    }

    private func services(_ updater: DemoUpdater) -> AppServices {
        var services = Demo.services()
        services.updater = updater
        services.preferences = Preferences(defaults: MemoryDefaults())
        return services
    }

    @Test func staysQuietWhenOffAndAsksWhenTurnedOn() {
        let updater = DemoUpdater(), sender = FakeSender(), defaults = MemoryDefaults()
        let services = services(updater)
        services.preferences.notifications = false
        let watcher = NotificationWatcher(
            services: services, sender: sender, defaults: defaults, freeBytes: { nil }, isInFront: { false })
        updater.availableVersion = "2.0.0"
        watcher.check()
        #expect(sender.sent.isEmpty && sender.asked == 0)
        services.preferences.notifications = true
        watcher.settingChanged()
        watcher.check()
        #expect(sender.asked == 1)
        #expect(sender.sent.isEmpty)
    }

    @Test func saysNothingWhileTheAppIsStillLaunching() async throws {
        let updater = DemoUpdater(), sender = FakeSender()
        updater.availableVersion = "2.0.0"
        var reads = 0
        let watcher = NotificationWatcher(
            services: services(updater), sender: sender, defaults: MemoryDefaults(),
            freeBytes: { reads += 1; return 1_000_000 }, isInFront: { false })
        watcher.start()
        updater.availableVersion = "2.1.0"
        try await Task.sleep(for: .milliseconds(200))
        #expect(sender.sent.isEmpty && sender.asked == 0 && reads == 0)
        watcher.stop()
    }

    @Test func aClosedTapGoesToTheIslandAndOnlyWithoutOneToMacOS() {
        for isThere in [true, false] {
            let sender = FakeSender(), battery = DemoBattery(level: 46, watts: 0, phase: .unplugged, mode: .adapterOnly)
            var services = services(DemoUpdater()), told: [Int] = []
            services.battery = battery
            let watcher = NotificationWatcher(
                services: services, sender: sender, defaults: MemoryDefaults(), freeBytes: { nil }, isInFront: { false },
                tellTapClosed: { told.append($0); return isThere })
            watcher.check()
            battery.status?.phase = .adapterOnly
            watcher.check()
            #expect(told == [46])
            #expect(sender.sent == (isThere ? [] : [.tapClosed]))
        }
    }

    @Test func readsTheDiskNowAndThenOnly() {
        var reads = 0
        let watcher = NotificationWatcher(
            services: services(DemoUpdater()), sender: FakeSender(), defaults: MemoryDefaults(),
            freeBytes: { reads += 1; return 50_000_000_000 }, isInFront: { false })
        let start = Date()
        for seconds in [0.0, 5, 200, 301] { watcher.check(now: start.addingTimeInterval(seconds)) }
        #expect(reads == 2)
    }

    @Test func doesNotRepeatAfterARelaunch() {
        let updater = DemoUpdater(), sender = FakeSender(), defaults = MemoryDefaults()
        updater.availableVersion = "2.0.0"
        let services = services(updater)
        for _ in 0..<2 {
            NotificationWatcher(services: services, sender: sender, defaults: defaults, freeBytes: { nil }, isInFront: { false }).check()
        }
        #expect(sender.sent == [.update])
    }
}

@MainActor
struct MainWindowTests {
    private func window(keepsFor: Duration) -> MainWindowController {
        let services = Demo.services()
        return MainWindowController(
            services: services, navigator: Navigator(), hooks: Composition.settingsHooks(services, demo: true) {}, reduceMotion: true,
            keepsFor: keepsFor
        ) {}
    }
    private let closing = Notification(name: NSWindow.willCloseNotification)

    @Test func aClosedWindowLetsItsPicturesGoAndDrawsAgainWhenOpened() async throws {
        let window = window(keepsFor: .zero)
        #expect(window.isDrawn)
        window.windowWillClose(closing)
        while window.isDrawn { try await Task.sleep(for: .milliseconds(5)) }
        window.reload()
        #expect(!window.isDrawn)
        window.prepare()
        #expect(window.isDrawn)
    }

    @Test func openingAgainSoonKeepsWhatWasOnScreen() async {
        let window = window(keepsFor: .milliseconds(20))
        window.windowWillClose(closing)
        window.prepare()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(window.isDrawn)
    }
}

/// The demo battery, counting how often its news was put away.
@MainActor
@Observable
private final class SeenBattery: BatteryService {
    private let demo = DemoBattery()
    @ObservationIgnored var dismissals = 0
    var status: BatteryStatus? { demo.status }
    var settings: ChargeSettings { demo.settings }
    var rules: [ChargeRule] { demo.rules }
    var lowPowerModeBelow: Int? { demo.lowPowerModeBelow }
    var lastError: String? { demo.lastError }
    var helperUpdateAvailable: Bool { demo.helperUpdateAvailable }
    var macModel: String { demo.macModel }
    func dismissNotice() { dismissals += 1 }
    func apply(_ settings: ChargeSettings) async {}
    func setMode(_ mode: PowerMode) async {}
    func save(rule: ChargeRule) async {}
    func delete(ruleID: UUID) async {}
    func setLowPowerMode(below level: Int?) async {}
    func samples(since: Date) async -> [BatterySample] { [] }
    func events(since: Date) async -> [BatteryEvent] { [] }
    func installHelper() async {}
    func removeHelper() async {}
    func retryCutoff() async {}
    func diagnosticReport() async -> String { "" }
}
