import AwetCore
import Foundation
import Testing

@testable import AwetIsland

@MainActor
struct IslandSetupTests {
    @Test func theBubbleListsSetupsButNeverOverAQuestion() {
        let chat = ChatModel(services: Demo.services())
        let setups = DemoSetups.four
        chat.showSetups(setups, active: setups[0].id) { _ in }
        #expect(chat.bubble?.setups.count == 4)
        chat.hush()
        chat.say("Lanjut?", actions: [BubbleAction(title: "Ya") {}])
        chat.showSetups(setups, active: nil) { _ in }
        #expect(chat.bubble?.setups.isEmpty == true)
        #expect(!chat.canOffer)
    }

    @Test func aPlanThatNeedsAYesBringsTheWindowUpAndOpensNothing() async {
        let demo = DemoSetups(.beforeSwitch)
        demo.stepDelay = 0
        var asked: [String] = []
        let id = demo.setups[1].id
        await SetupLaunch.open(id, demo) { asked.append($0) }
        #expect(asked == ["setup:open.\(id.uuidString)"])
        #expect(demo.activeID != id)
    }

    @Test func aYesToClosingTheRestNeverAsksTheWindowToOpenTheSetupAgain() async throws {
        let demo = DemoSetups(.active)
        demo.stepDelay = 0
        let setup = demo.setups[0], chat = AppReference(bundleID: "test.chat", name: "Chat")
        let offer = SetupOffer(setupID: setup.id, name: setup.name, reason: .closeOthers([chat]), expires: .distantFuture)
        demo.offers = [offer]
        var asked: [String] = []
        await SetupLaunch.open(try #require(await demo.accept(offer.id)), demo) { asked.append($0) }
        #expect(asked == ["setup:close.\(offer.id.uuidString)"])

        let island = testIsland([.battery], live: false)
        island.openMainWindow = { asked.append($0) }
        island.follow(.offer(offer, symbol: setup.symbol))
        #expect(asked == Array(repeating: "setup:close.\(offer.id.uuidString)", count: 2))
    }
}
