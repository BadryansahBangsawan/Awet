import AppKit
import Testing

@testable import AwetIsland

@MainActor
@Suite struct KeyboardTests {
    /// A panel that could still become key would be handed the keyboard when another panel closes.
    @Test func theMascotLetsGoOfTheKeyboardWithItsFocus() {
        let panel = CompanionPanel(level: .floating, behaviour: [])
        panel.dropsKeys = true
        #expect(!panel.canBecomeKey)
        panel.takesKeys = true
        panel.resignKey()
        #expect(!panel.canBecomeKey)
    }
}
