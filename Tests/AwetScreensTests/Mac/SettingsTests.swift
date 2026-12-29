import AwetCore
import Foundation
import Testing

@testable import AwetScreens

@MainActor
private final class FakeHooks: SettingsHooks {
    var opensAtLogin = true
    var canRemoveAwet = true
    var fails = false
    private(set) var removed = false
    private(set) var revealed = false

    func setOpensAtLogin(_ on: Bool) throws {
        if fails { throw SettingsHookError("Ditolak") }
        opensAtLogin = on
    }
    func removeAwet() async throws { removed = true }
    func revealAwet() { revealed = true }
}

@MainActor
struct SettingsActionTests {
    @Test func excludingAddsFullPathsOnce() {
        let cleanup = DemoCleanup()
        cleanup.excludedPaths = ["~/Projects/arsip"]
        let model = SettingsModel()
        model.exclude([URL(fileURLWithPath: "/u/a/Projects/arsip"), URL(fileURLWithPath: "/u/a/Music")], cleanup, home: "/u/a")
        #expect(cleanup.excludedPaths == ["~/Projects/arsip", "/u/a/Music"])
        #expect(model.notice?.text == "Udah ada di daftar")
    }

    @Test func aRemovedPathCanBePutBack() {
        let cleanup = DemoCleanup()
        cleanup.excludedPaths = ["/a", "/b"]
        let model = SettingsModel()
        model.include("/a", cleanup)
        #expect(cleanup.excludedPaths == ["/b"] && model.notice?.button == "Urungkan")
        model.undoInclude(cleanup)
        #expect(Set(cleanup.excludedPaths) == ["/a", "/b"] && model.notice == nil)
    }

    @Test func pathsUnderHomeAreShownShort() {
        #expect(SettingsModel.short("/u/a/Music", home: "/u/a") == "~/Music")
        #expect(SettingsModel.short("/u/ab/Music", home: "/u/a") == "/u/ab/Music")
    }

    @Test func halfHoursWrapAroundMidnight() {
        #expect(SettingsText.stepped(540, by: 1) == 570)
        #expect(SettingsText.stepped(550, by: 1) == 570)
        #expect(SettingsText.stepped(550, by: -1) == 540)
        #expect(SettingsText.stepped(0, by: -1) == 1410)
        #expect(SettingsText.stepped(1410, by: 1) == 0)
        #expect(SettingsText.schedule(CleanSchedule(enabled: true)) == "Min 09.00")
    }

    @Test func aRefusedLoginItemKeepsTheSwitchAndSaysWhy() {
        let hooks = FakeHooks()
        hooks.fails = true
        let model = SettingsModel()
        model.setLogin(false, hooks)
        #expect(model.opensAtLogin && model.notice?.text == "Ditolak")
    }

    @Test func removingAwetTakesTheHelperOutFirst() async {
        let battery = DemoBattery()
        let hooks = FakeHooks()
        await SettingsModel().removeAwet(battery, hooks)
        #expect(battery.status?.phase == .helperMissing && !hooks.opensAtLogin && hooks.removed && !hooks.revealed)
    }

    @Test func aHelperThatStaysStopsTheRemoval() async {
        let battery = DemoBattery()
        battery.lastError = "Password-nya salah"
        let hooks = FakeHooks()
        let model = SettingsModel()
        await model.removeAwet(battery, hooks)
        #expect(!hooks.removed && hooks.opensAtLogin && model.notice?.text == "Password-nya salah")
    }

    @Test func withoutSelfRemovalTheUserFinishesInFinder() async {
        let hooks = FakeHooks()
        hooks.canRemoveAwet = false
        let model = SettingsModel()
        await model.removeAwet(DemoBattery(), hooks)
        #expect(model.finishInFinder && hooks.revealed && !hooks.removed)
        let parts = RemoveAwetPage.parts(canRemoveAwet: false)
        #expect(!parts.gone.contains { $0.text == "App Awet" } && parts.stays.contains { $0.text == "App Awet" })
    }

    @Test func everySearchResultLandsOnItsSetting() {
        let pages = [
            "mascot": "mascot", "island": "island", "islandBehaviour": "behaviour", "launch": "main", "cleanSchedule": "schedule", "notifications": "main",
            "sounds": "main", "language": "language", "appearance": "main", "diskAccess": "permissions", "permissions": "permissions", "batteryAccess": "battery",
            "excluded": "excluded", "history": "history", "version": "update", "uninstall": "uninstall",
        ]
        for (name, page) in pages {
            let route = SettingsRoute("settings.\(name)")
            #expect(route?.page == page, "\(name)")
            #expect((route?.tile != nil) == (page == "main"), "\(name)")
        }
        #expect(SettingsRoute("mascot")?.page == "mascot")
        #expect(SettingsRoute("junk.cache") == nil)
    }

    @Test func onlyBuiltIslandPagesAreOffered() {
        #expect(IslandPagesPage.shown(IslandPage.available, coolerKnown: true).last == .cooler)
        #expect(IslandPagesPage.shown(IslandPage.available, coolerKnown: false) == [
            .agent, .monitor, .battery, .cleaning, .music, .notifications, .calendar, .timer, .downloads, .sound,
            .clipboard, .notes, .camera, .capture, .files, .controls, .tools, .watch, .setups, .accessories,
        ])
        // These read the clipboard, the camera, files or the network, so the user switches them on.
        #expect(IslandPage.initial.isDisjoint(with: [.clipboard, .notes, .camera, .capture, .files, .tools, .watch]))
    }
}
