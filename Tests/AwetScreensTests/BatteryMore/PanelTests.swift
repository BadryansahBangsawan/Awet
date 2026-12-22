import AwetCore
import Testing
@testable import AwetScreens

@MainActor
struct PanelTests {
    @Test func thePanelTurnsOffOnlyAfterItHasBeenSeen() {
        var state = PanelPresenceState()
        state.report(hasWindow: true, isVisible: false)
        #expect(state.isOpen)
        state.report(hasWindow: true, isVisible: true)
        state.report(hasWindow: false, isVisible: false)
        #expect(!state.isOpen)
        state.report(hasWindow: true, isVisible: true)
        #expect(state.isOpen)
    }
}
