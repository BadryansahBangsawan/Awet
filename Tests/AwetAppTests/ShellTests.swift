import AppKit
import AwetCore
import Foundation
import Testing
@testable import AwetApp

/// Preferences that live only as long as the test.
private func scratchDefaults() -> UserDefaults {
    let name = "awet.apptests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removePersistentDomain(forName: name)
    return defaults
}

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
struct ShortcutTests {
    private final class FakeKeys: HotKeyRegistering {
        var registered: Shortcut?
        var refused: Set<Int> = []
        func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
            guard !refused.contains(shortcut.keyCode) else { return false }
            registered = shortcut
            return true
        }
        func unregister() { registered = nil }
    }

    private func make(_ keys: FakeKeys, _ defaults: UserDefaults, system: [Shortcut] = []) -> OpenShortcut {
        OpenShortcut(defaults: defaults, registrar: keys, systemShortcuts: { system }, action: {})
    }

    @Test func isOffUntilSetAndComesBackAfterARelaunch() {
        let keys = FakeKeys(), defaults = scratchDefaults()
        let shortcut = make(keys, defaults)
        shortcut.reload()
        #expect(keys.registered == nil)
        let wanted = Shortcut(keyCode: 0, modifiers: [.command, .option])
        #expect(shortcut.set(wanted) == .set)
        let again = make(FakeKeys(), defaults)
        again.reload()
        #expect(again.current == wanted)
        again.clear()
        #expect(again.current == nil)
        #expect(defaults.string(forKey: "shortcut.open") == nil)
    }

    @Test func refusesKeysThatBelongToSomethingElse() {
        let keys = FakeKeys()
        let spotlight = Shortcut(keyCode: 49, modifiers: .command)
        let shortcut = make(keys, scratchDefaults(), system: [spotlight])
        #expect(shortcut.set(Shortcut(keyCode: 0, modifiers: .shift)) == .needsModifier)
        #expect(shortcut.set(Shortcut(keyCode: 8, modifiers: .command)) == .usedByApps)
        #expect(shortcut.set(spotlight) == .usedByMacOS)
        #expect(keys.registered == nil)
    }

    @Test func aRefusedKeyKeepsTheOneThatWorks() {
        let keys = FakeKeys(), defaults = scratchDefaults()
        keys.refused = [11]
        let shortcut = make(keys, defaults)
        let good = Shortcut(keyCode: 0, modifiers: [.control, .option])
        #expect(shortcut.set(good) == .set)
        #expect(shortcut.set(Shortcut(keyCode: 11, modifiers: [.control, .option])) == .taken)
        #expect(keys.registered == good)
        #expect(shortcut.current == good)
    }
}

@MainActor
struct LoginLaunchTests {
    private final class FakeLogin: LoginRegistering {
        var state: LoginState = .off
        var fails = false
        func register() throws {
            if fails { throw CocoaError(.featureUnsupported) }
            state = .on
        }
        func unregister() throws { state = .off }
    }

    @Test func followsTheSystemAndSaysWhyItFailed() {
        let fake = FakeLogin()
        let login = LoginLaunch(login: fake)
        #expect(login.state == .off)
        login.set(true)
        #expect(login.state == .on)
        #expect(login.errorText == nil)
        login.set(false)
        fake.fails = true
        login.set(true)
        #expect(login.state == .off)
        #expect(login.errorText != nil)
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

    @Test func theCompanionAsksForARoomOrTheMascotPicker() {
        #expect(CompanionTarget("battery").room == .battery)
        #expect(CompanionTarget("mascot").room == .settings)
        #expect(CompanionTarget("mascot").request == "mascot")
    }

    @Test func realServicesInventNothing() {
        let apps = EmptyApps(), system = EmptySystem(), agents = EmptyAgents()
        let cleanup = EmptyCleanup(disk: DiskSpace(totalBytes: 100, freeBytes: 40))
        #expect(apps.apps.value == nil && apps.updates.value == nil)
        #expect(system.vitals == nil && system.protection.isEmpty)
        #expect(agents.installedTools.isEmpty && agents.sessions.isEmpty)
        #expect(cleanup.isScanning && cleanup.groups.map(\.kind) == JunkKind.allCases)
        #expect(cleanup.groups.allSatisfy { $0.items.isEmpty })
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
        services.preferences = Preferences(defaults: scratchDefaults())
        return services
    }

    @Test func staysQuietWhenOffAndAsksWhenTurnedOn() {
        let updater = DemoUpdater(), sender = FakeSender(), defaults = scratchDefaults()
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
            services: services(updater), sender: sender, defaults: scratchDefaults(),
            freeBytes: { reads += 1; return 1_000_000 }, isInFront: { false })
        watcher.start()
        updater.availableVersion = "2.1.0"
        try await Task.sleep(for: .milliseconds(200))
        #expect(sender.sent.isEmpty && sender.asked == 0 && reads == 0)
        watcher.stop()
    }

    @Test func readsTheDiskNowAndThenOnly() {
        var reads = 0
        let watcher = NotificationWatcher(
            services: services(DemoUpdater()), sender: FakeSender(), defaults: scratchDefaults(),
            freeBytes: { reads += 1; return 50_000_000_000 }, isInFront: { false })
        let start = Date()
        for seconds in [0.0, 5, 200, 301] { watcher.check(now: start.addingTimeInterval(seconds)) }
        #expect(reads == 2)
    }

    @Test func doesNotRepeatAfterARelaunch() {
        let updater = DemoUpdater(), sender = FakeSender(), defaults = scratchDefaults()
        updater.availableVersion = "2.0.0"
        let services = services(updater)
        for _ in 0..<2 {
            NotificationWatcher(services: services, sender: sender, defaults: defaults, freeBytes: { nil }, isInFront: { false }).check()
        }
        #expect(sender.sent == [.update])
    }
}
