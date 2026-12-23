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

    /// False: this press does nothing.
    var hearsPress: () -> Bool = { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !hearsPress() { return }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    /// AppKit would push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// A panel that keeps `takesKeys` would be the next in line when another panel of ours closes, and swallow what the
    /// user types into their own app. So the wish ends with the focus.
    var dropsKeys = false
    override func resignKey() {
        super.resignKey()
        if dropsKeys { takesKeys = false }
    }

    /// Gives the keyboard back to the app the user was in.
    func returnKeys() {
        guard isKeyWindow else { return }
        takesKeys = false
        orderOut(nil)
        orderFrontRegardless()
    }
}
