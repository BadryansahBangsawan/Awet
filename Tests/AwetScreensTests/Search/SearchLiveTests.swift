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
            let defaults = try #require(UserDefaults(suiteName: "awet.test.search.live.\(UUID().uuidString)"))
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
        await run.stage.rest(0.6)
        await run.stage.type("spo")
        await run.stage.press(.returnKey)
        #expect(!run.navigator.isSearching && run.navigator.room == .apps && run.navigator.request == "com.spotify.client")
        run.stage.window.close()
    }

    @Test func arrowsAndTabMoveTheSelection() async throws {
        for (keys, room, uninstalls) in [
            ([WelcomeStage.Key.right], Room.cleanup, false), ([.tab, .tab], .apps, true), ([.left], .apps, true),
            ([.right, .right, .left], .cleanup, false),
        ] {
            let run = try Run(still: true)
            await run.stage.rest(0.6)
            await run.stage.type("spo")
            for key in keys { await run.stage.press(key) }
            await run.stage.press(.returnKey)
            #expect(run.navigator.room == room && (run.services.apps.requestedUninstall != nil) == uninstalls, "\(keys)")
            run.stage.window.close()
        }
        // Down from the first suggestion is the one below it.
        let run = try Run(still: true)
        await run.stage.rest(0.6)
        await run.stage.press(.down)
        await run.stage.press(.returnKey)
        #expect(run.navigator.room == .apps && run.navigator.page[.apps] == "updates")
        run.stage.window.close()
    }

    @Test(arguments: ["", "spo"]) func escapeCloses(query: String) async throws {
        let run = try Run(still: false)
        await run.stage.rest(0.6)
        await run.stage.type(query)
        await run.stage.press(.escape)
        #expect(!run.navigator.isSearching && run.navigator.room == .summary)
        run.stage.window.close()
    }

    @Test func aClickOpensAResultAndTheCrossCloses() async throws {
        let first = try Run(still: true)
        await first.stage.rest(0.6)
        await first.stage.type("spo")
        // "Hapus", the third object.
        await first.stage.click(560, 220)
        #expect(first.navigator.room == .apps && first.services.apps.requestedUninstall != nil)
        first.stage.window.close()
        let second = try Run(still: true)
        await second.stage.rest(0.6)
        await second.stage.click(602, 132)
        #expect(!second.navigator.isSearching)
        second.stage.window.close()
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
