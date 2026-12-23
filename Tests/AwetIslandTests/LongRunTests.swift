import AppKit
import AwetCore
import class AwetUI.ScreenPresence
import SwiftUI
import Testing

@testable import AwetIsland

/// The cleaning service of the demo, with a count of what the island asks it to do.
@MainActor
@Observable
final class CountingCleanup: CleanupService {
    let demo = DemoCleanup()
    private(set) var diskReads = 0

    var disk: DiskSpace { demo.disk }
    var groups: [JunkGroup] { demo.groups }
    var isScanning: Bool { demo.isScanning }
    var isCleaning: Bool { demo.isCleaning }
    var lastScan: Date? { demo.lastScan }
    var hasDiskAccess: Bool { demo.hasDiskAccess }
    var history: [CleanRecord] { demo.history }
    var trash: TrashContent? { demo.trash }
    var excludedPaths: [String] { demo.excludedPaths }
    var projectFolders: [ProjectFolder] { demo.projectFolders }
    var schedule: CleanSchedule { demo.schedule }
    var lastScheduledClean: ScheduledClean? { demo.lastScheduledClean }

    func scan() async { await demo.scan() }
    func cancelScan() { demo.cancelScan() }
    func clean(_ items: [JunkItem]) async -> CleanResult { await demo.clean(items) }
    func putBack(_ result: CleanResult) async -> CleanResult { await demo.putBack(result) }
    func exclude(_ path: String) { demo.exclude(path) }
    func include(_ path: String) { demo.include(path) }
    func addProjectFolder(_ url: URL) -> ProjectFolderAnswer { demo.addProjectFolder(url) }
    func removeProjectFolder(_ path: String) { demo.removeProjectFolder(path) }
    func setSchedule(_ schedule: CleanSchedule) { demo.setSchedule(schedule) }
    func refreshDiskAccess() { demo.refreshDiskAccess() }
    func refreshDisk() { diskReads += 1 }
    func refreshTrash() async { await demo.refreshTrash() }
    func emptyTrash() async -> CleanResult { await demo.emptyTrash() }
}

/// What goes wrong in an app that runs for weeks, or on a Mac that lacks something.
@MainActor
struct LongRunTests {
    private let cleanup = CountingCleanup()

    private func services(_ change: (inout AppServices) -> Void = { _ in }) -> AppServices {
        var services = Demo.services()
        services.preferences = Preferences(defaults: MemoryDefaults())
        services.preferences.islandPages = Set(IslandPage.allCases)
        services.cleanup = cleanup
        change(&services)
        return services
    }

    private func controller(_ services: AppServices, isLocked: Bool = false) -> CompanionController {
        _ = NSApplication.shared
        let controller = CompanionController(
            services: services, mascotFolder: AwetResources.url("mascots"), models: .fakes(),
            watch: ScreenWatch(presence: ScreenPresence(asleep: false, locked: isLocked)))
        // Behind the desktop picture: nobody sees these windows and they take no click.
        controller.dress = {
            $0.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            $0.ignoresMouseEvents = true
        }
        controller.chat.announce = { _ in }
        return controller
    }

    @Test func theTimerAndTheWatcherSoundLikeAllOtherNews() {
        let services = services()
        let controller = controller(services)
        var chimes = 0
        controller.chime = { chimes += 1 }
        services.preferences.sounds = true
        controller.island.timer.onDone(5)
        controller.island.models.watch.onNews(WatchNews(id: UUID(), kind: .ended, name: "ffmpeg"))
        #expect(chimes == 2)
        #expect(controller.island.log.entries.count == 2)
        services.preferences.sounds = false
        controller.island.timer.onDone(5)
        #expect(chimes == 2)
    }

    @Test func aNewLanguageKeepsTheMacAwakeAndTheAgentAtWork() async throws {
        let agents = DemoAgents()
        agents.projectFolder = URL(fileURLWithPath: "/demo/proyek")
        let services = services { $0.agents = agents }
        services.preferences.placement = .both
        let controller = controller(services)
        controller.start()
        defer { controller.stop() }
        controller.island.models.control.press(.open)
        controller.chat.draft = "rapihin kodenya"
        controller.chat.submit()
        await until { controller.chat.isWorking }
        let before = try #require(controller.window)
        controller.reloadLanguage()
        #expect(controller.island.models.control.awake == .open)
        #expect(controller.chat.isWorking)
        let after = try #require(controller.window)
        #expect(after !== before && after.isShown && !before.isShown)
    }

    @Test func aStartBehindALockedScreenShowsAndMovesNothing() throws {
        let services = services()
        services.preferences.placement = .both
        let controller = controller(services, isLocked: true)
        controller.start()
        defer { controller.stop() }
        #expect(try #require(controller.window).isShown == false)
        #expect(try #require(controller.mascot).isPaused)
    }

    @Test func withoutDiskAccessTheChatSaysSoInsteadOfOfferingTheCheckForEver() async {
        cleanup.demo.hasDiskAccess = false
        cleanup.demo.lastScan = nil
        cleanup.demo.groups = JunkKind.allCases.map { JunkGroup(kind: $0, state: .needsDiskAccess) }
        let permissions = DemoPermissions(.denied)
        let chat = ChatModel(services: services { $0.permissions = permissions })
        chat.announce = { _ in }
        for question in [LocalQuestion.junk, .clean] {
            chat.answer(question)
            #expect(chat.bubble?.actions.map(\.title) == [t("Akses disk"), t("Nanti")])
            chat.bubble?.actions.first?.run()
        }
        await until { permissions.asked == [.disk, .disk] }
        #expect(permissions.asked == [.disk, .disk])
    }

    @Test func aGrantedDiskThatNeedsANewStartOffersThat() async {
        cleanup.demo.hasDiskAccess = false
        let permissions = DemoPermissions(.granted)
        permissions.needsReopen = true
        let chat = ChatModel(services: services { $0.permissions = permissions })
        chat.announce = { _ in }
        chat.answer(.junk)
        #expect(chat.bubble?.actions.first?.title == t("Buka ulang Awet"))
        chat.bubble?.actions.first?.run()
        await until { permissions.reopened == 1 }
        #expect(permissions.reopened == 1 && permissions.asked.isEmpty)
    }

    @Test func withoutDiskAccessThePageOffersItInsteadOfACheck() {
        cleanup.demo.hasDiskAccess = false
        cleanup.demo.lastScan = nil
        cleanup.demo.groups = []
        let face = CleaningFace(cleanup, now: Demo.now)
        #expect(face.title == t("Butuh akses disk") && face.action == .diskAccess)
    }

    @Test func aJunkSizeOlderThanADaySaysWhenItWasMeasured() {
        cleanup.demo.lastScan = Demo.now
        #expect(CleaningFace(cleanup, now: Demo.now + 86_000).detail == t("bisa dikuras"))
        #expect(CleaningFace(cleanup, now: Demo.now + 3 * 86_400).detail == t("Terakhir dicek %@", t("%ld hari lalu", 3)))
        let chat = ChatModel(services: services())
        chat.announce = { _ in }
        chat.now = { Demo.now + 3 * 86_400 }
        chat.answer(.junk)
        #expect(chat.bubble?.text.hasSuffix(t("Terakhir dicek %@", t("%ld hari lalu", 3)) + ".") == true)
    }

    @Test func theFreeSpaceIsReadAgainWheneverItIsShown() {
        let services = services()
        let island = IslandModel(services: services, notch: testNotch, models: .fakes(), isLive: false)
        island.open(.page(.cleaning))
        #expect(cleanup.diskReads == 1)
        island.show(.page(.monitor))
        #expect(cleanup.diskReads == 2)
        island.show(.page(.timer))
        #expect(cleanup.diskReads == 2)
        let chat = ChatModel(services: services)
        chat.announce = { _ in }
        chat.answer(.junk)
        #expect(cleanup.diskReads == 3)
    }

    @Test func aMacWithoutBatterySaysSo() throws {
        let battery = DemoBattery()
        battery.status = nil
        let services = services { $0.battery = battery }
        let chat = ChatModel(services: services)
        chat.announce = { _ in }
        chat.answer(.battery)
        #expect(chat.bubble?.text == t("Mac ini jalan langsung dari colokan") + ".")
        chat.answer(.chargeFull)
        #expect(chat.bubble?.text == t("Mac ini jalan langsung dari colokan") + ".")

        func picture(_ view: some View) -> Data? {
            ImageRenderer(content: view.frame(width: 548).environment(\.isStill, true)).nsImage?.tiffRepresentation
        }
        let island = IslandModel(services: services, notch: testNotch, models: .fakes(), isLive: false)
        let page = try #require(picture(BatteryPage(model: island)))
        #expect(page == picture(EmptyObject(.batteryMedium, t("Nggak ada baterai")).frame(height: 178)))
    }

    @Test func aPointerNeverSwitchesTheCameraOn() {
        let island = testIsland([.camera, .files], live: false)
        island.openByHover()
        #expect(island.stage == .open(.page(.files)))
        island.open(.page(.camera))
        island.close()
        island.openByHover()
        #expect(island.stage == .open(.page(.files)))
        let alone = testIsland([.camera], live: false)
        alone.openByHover()
        #expect(alone.stage == .open(.all))
    }

    @Test func theMascotHasANameForVoiceOverFromTheStart() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let mascot = MascotDriver(preferences: Preferences(defaults: MemoryDefaults()), screen: screen)
        mascot.show(sheet: SpriteSheet(id: "oyen", folder: AwetResources.url("mascots")))
        #expect(mascot.panel.contentView?.accessibilityLabel()?.isEmpty == false)
    }

    /// A window behind the desktop picture, with the pointer resting on the closed island.
    private func window(_ model: IslandModel) -> IslandWindow {
        _ = NSApplication.shared
        var hand = Hand()
        hand.place = { CGPoint(x: testNotch.notch.midX, y: testNotch.notch.midY) }
        hand.clicksElsewhere = { _ in nil }
        let window = IslandWindow(model: model, hand: hand)
        window.panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.panel.ignoresMouseEvents = true
        window.show()
        return window
    }

    /// Asleep with the pointer on it: what it knew about the pointer is gone on waking.
    @Test func wakingUpItIsNotStillHovered() {
        let model = IslandModel(services: services(), notch: testNotch, models: .fakes(), isLive: false)
        let window = window(model)
        (window.panel.contentView as? IslandHost)?.onHover()
        #expect(model.stage == .hint)
        window.hide()
        #expect(model.stage == .closed)
    }

    @Test func sleepingAndWakingDoesNotAddFollowers() async {
        let model = IslandModel(services: services(), notch: testNotch, models: .fakes(), isLive: false)
        let window = window(model)
        defer { window.hide() }
        for _ in 0..<5 {
            window.hide()
            window.show()
        }
        let before = window.follows
        model.open()
        await until { window.follows > before }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(window.follows - before == 1)
    }
}

private let testNotch = NotchGeometry(
    screen: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, left: CGRect(x: 0, y: 924, width: 645, height: 32),
    right: CGRect(x: 825, y: 924, width: 645, height: 32), menuBar: 33)

/// Awet can start behind a locked screen: at login, or after an update at night.
@MainActor
struct ScreenWatchTests {
    @Test func startingBehindALockedScreenRestsAtOnce() {
        let screen = ScreenPresence(asleep: false, locked: true)
        let watch = ScreenWatch(presence: screen)
        var changes = 0
        watch.onChange = { changes += 1 }
        watch.start()
        #expect(watch.isAway && changes == 1)
        screen.note(locked: false)
        #expect(!watch.isAway && changes == 2)
        // Asleep and locked, then only awake again: still nobody there.
        screen.note(asleep: true)
        screen.note(locked: true)
        screen.note(asleep: false)
        #expect(watch.isAway && changes == 3)
        // Unlocked while nobody listened.
        watch.stop()
        screen.note(locked: false)
        watch.start()
        #expect(!watch.isAway && changes == 4)
        watch.stop()
    }
}
