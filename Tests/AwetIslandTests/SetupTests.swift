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
}
