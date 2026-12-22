import AppKit
import AwetCore
import Testing
@testable import AwetApp

@MainActor
struct PanelTests {
    /// AwetRoot fills the space it is given, so the popover needs a height that comes from the panel itself.
    @Test func thePopoverGetsTheHeightOfItsPanel() {
        let panel = Composition.panel(Demo.services())({ _ in })
        let size = panel.view.fittingSize
        #expect(size.width == 300)
        #expect(size.height > 350 && size.height < 460)
    }
}
