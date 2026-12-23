import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing
@testable import AwetScreens

/// The real pages in a window off the screen: what they read when they appear, and where their buttons lead.
@MainActor
@Suite(.serialized)
struct SummaryLiveTests {
    private func stage(_ services: AppServices, _ navigator: Navigator) -> WelcomeStage {
        services.preferences.onboardingDone = true
        return WelcomeStage(ShellView(services: services, navigator: navigator, reduceMotion: true))
    }

    @Test func ringkasReadsWhenItAppearsAndWhenAwetComesBack() async {
        let system = CountingSystem()
        let cleanup = FakeCleanup()
        var services = Demo.services()
        services.system = system
        services.cleanup = cleanup
        let stage = stage(services, Navigator())
        await stage.until { system.protectionReads == 1 && cleanup.diskReads == 1 }
        #expect(system.protectionReads == 1 && cleanup.diskReads == 1)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        await stage.until { system.protectionReads == 2 }
        #expect(system.protectionReads == 2)
        stage.window.close()
    }

    @Test func thePanelReadsTheFreeSpaceWhenItAppears() async {
        let cleanup = FakeCleanup()
        var services = Demo.services()
        services.cleanup = cleanup
        let stage = WelcomeStage(PanelView().services(services))
        await stage.until { cleanup.diskReads > 0 && cleanup.accessReads > 0 }
        #expect(cleanup.diskReads > 0 && cleanup.accessReads > 0)
        stage.window.close()
    }

    /// The arrow of the disk tank means the junk, not the tab used last, and the disk access tile means the permissions.
    /// A click on the tank itself does what its arrow does, but its tap gesture does not hear a made-up event.
    @Test func theTankAndTheDiskAccessTileOpenThePageTheyName() async {
        let width = Metrics.windowSize.width - 124
        let right = Metrics.roomX + width
        let ways: [(CGPoint, Room, String)] = [
            (CGPoint(x: right - 35, y: 419), .cleanup, "clean"),
            (CGPoint(x: Metrics.roomX + 100, y: 526), .settings, "permissions"),
        ]
        for (point, room, page) in ways {
            let services = Demo.services()
            let cleanup = DemoCleanup()
            cleanup.hasDiskAccess = false
            var changed = services
            changed.cleanup = cleanup
            let navigator = Navigator()
            navigator.open(.cleanup, page: "duplicates")
            navigator.open(.summary, request: "disk")
            let stage = stage(changed, navigator)
            await stage.rest(0.4)
            // The first window of a run takes a moment before it hears a click.
            for _ in 0..<5 where navigator.room != room { await stage.click(point.x, point.y) }
            #expect(navigator.room == room && navigator.page[room] == page, "\(point)")
            stage.window.close()
        }
    }

    @Test func openingTheSearchReadsTheAppsAgain() async {
        let apps = FakeApps()
        apps.apps = .ready([app("one")])
        var services = Demo.services()
        services.apps = apps
        let navigator = Navigator()
        navigator.isSearching = true
        let stage = stage(services, navigator)
        await stage.until { apps.calls.contains("load") }
        #expect(apps.calls.contains("load"))
        stage.window.close()
    }
}
