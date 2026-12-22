import AwetCore
import AwetUI
import Foundation
import SwiftUI
import Testing
@testable import AwetScreens

/// Real keys in the real card, with the shell around it.
@MainActor
@Suite(.serialized)
struct SearchLiveTests {
    @MainActor
    private struct Run {
        let stage: WelcomeStage
        let services = Demo.services()
        let navigator = Navigator()

        init(still: Bool) throws {
            let defaults = try #require(UserDefaults.temporary())
            services.preferences.onboardingDone = true
            let registry = RoomRegistry()
            for room in Room.allCases { registry.add(room) { Color.clear } }
            registry.setSearch { SearchCard(defaults: defaults) }
            navigator.isSearching = true
            stage = WelcomeStage(ShellView(services: services, registry: registry, navigator: navigator, reduceMotion: still))
        }
    }

    @Test(arguments: [true, false]) func typeAndReturnOpensTheFirstResult(still: Bool) async throws {
        let run = try Run(still: still)
        await run.stage.fieldIsReady()
        await run.stage.type("spo")
        await run.stage.press(.returnKey)
        await run.stage.until { !run.navigator.isSearching }
        #expect(!run.navigator.isSearching && run.navigator.room == .apps && run.navigator.request == "com.spotify.client")
        run.stage.window.close()
    }

    /// Cmd+K after a click on the rail. In the real window SwiftUI dropped the focus here (see `takesKeyboard`); this
    /// off-screen window never showed that, so check a change to the focus in the app as well.
    @Test(arguments: [true, false]) func theFieldTakesTheKeysAfterAClickOnTheRail(still: Bool) async throws {
        let services = Demo.services()
        services.preferences.onboardingDone = true
        let navigator = Navigator()
        let stage = WelcomeStage(ShellView(services: services, navigator: navigator, reduceMotion: still))
        await stage.rest(0.3)
        stage.window.selectNextKeyView(nil)
        await stage.rest(0.1)
        #expect(!(stage.window.firstResponder is NSWindow))
        // "Baterai".
        await stage.click(50, 155)
        #expect(navigator.room == .battery)
        await stage.rest(0.3)
        for _ in 0..<3 {
            navigator.isSearching = true
            await stage.fieldIsReady()
            #expect(stage.window.firstResponder is NSText)
            navigator.isSearching = false
            await stage.rest(0.4)
        }
        stage.window.close()
    }

    @Test func arrowsAndTabMoveTheSelection() async throws {
        for (keys, room, uninstalls) in [
            ([WelcomeStage.Key.right], Room.cleanup, false), ([.tab, .tab], .apps, true), ([.left], .apps, true),
            ([.right, .right, .left], .cleanup, false),
        ] {
            let run = try Run(still: true)
            await run.stage.fieldIsReady()
            await run.stage.type("spo")
            for key in keys { await run.stage.press(key) }
            await run.stage.press(.returnKey)
            #expect(run.navigator.room == room && (run.services.apps.requestedUninstall != nil) == uninstalls, "\(keys)")
            run.stage.window.close()
        }
        // Down from the first suggestion is the one below it.
        let run = try Run(still: true)
        await run.stage.fieldIsReady()
        await run.stage.press(.down)
        await run.stage.press(.returnKey)
        #expect(run.navigator.room == .apps && run.navigator.page[.apps] == "updates")
        run.stage.window.close()
    }

    @Test(arguments: ["", "spo"]) func escapeCloses(query: String) async throws {
        let run = try Run(still: false)
        await run.stage.fieldIsReady()
        await run.stage.type(query)
        await run.stage.press(.escape)
        #expect(!run.navigator.isSearching && run.navigator.room == .summary)
        run.stage.window.close()
    }

    @Test func aClickOpensAResultAndTheCrossCloses() async throws {
        let first = try Run(still: true)
        await first.stage.fieldIsReady()
        await first.stage.type("spo")
        // "Hapus", the third object.
        await first.stage.click(560, 220)
        #expect(first.navigator.room == .apps && first.services.apps.requestedUninstall != nil)
        first.stage.window.close()
        let second = try Run(still: true)
        await second.stage.fieldIsReady()
        await second.stage.click(602, 132)
        #expect(!second.navigator.isSearching)
        second.stage.window.close()
    }

    /// Every result lands on a real page, and the page takes the request it was sent.
    @Test func theRealRoomsAnswerEveryResult() async throws {
        let services = Demo.services()
        services.preferences.onboardingDone = true
        let navigator = Navigator()
        let defaults = try #require(UserDefaults.temporary())
        let model = SearchModel(defaults: defaults)
        let apps = services.apps.apps.value ?? []
        let stage = WelcomeStage(ShellView(services: services, navigator: navigator, reduceMotion: true))
        await stage.rest(0.4)
        let app = try #require(apps.first { $0.name == "Spotify" })
        let targets = SearchCatalog.targets(apps: [app], groups: services.cleanup.groups) + SearchCatalog.row(for: app)
        for target in targets {
            model.open(target, with: navigator, apps: services.apps)
            await stage.rest(0.25)
            let pages = RoomRegistry.standard.pages[target.room]?.map(\.id) ?? []
            #expect(navigator.room == target.room && pages.contains(target.page ?? "main"), "\(target.id)")
            #expect(target.page == nil || navigator.page[target.room] == target.page, "\(target.id)")
            #expect(navigator.request == nil && services.apps.requestedUninstall == nil, "\(target.id) was not taken")
        }
        #expect(services.apps.apps.value?.count == apps.count)
        stage.window.close()
    }

    @Test func nothingRunsAtRest() async throws {
        let run = try Run(still: false)
        await run.stage.type("spo")
        var waited = 0.0
        while waited < 15, FrameClock.shared.isRunning || waited < 0.5 {
            await run.stage.rest(0.25)
            waited += 0.25
        }
        #expect(!FrameClock.shared.isRunning)
        run.stage.window.close()
    }
}
