import AppKit

/// A clear window that floats above others and never brings Awet to the front.
final class CompanionPanel: NSPanel {
    var takesKeys = false

    init(level: NSWindow.Level, behaviour: NSWindow.CollectionBehavior) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.level = level
        collectionBehavior = behaviour
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = false
        isMovable = false
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    /// AppKit would push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Gives the keyboard back to the app the user was in.
    func returnKeys() {
        guard isKeyWindow else { return }
        takesKeys = false
        orderOut(nil)
        orderFrontRegardless()
    }
}
