import AppKit
import AwetCore

/// Draws one frame and passes on what the hand does. It never decides anything.
final class MascotView: NSView {
    enum Hand {
        case touch, press(NSPoint), drag(NSPoint, TimeInterval), release, click, hover(CGFloat, TimeInterval), leave
        case bigger, smaller, talk, step(CGFloat), hop, escape
    }

    var onHand: (Hand) -> Void = { _ in }
    var menuItems: () -> [NSMenuItem] = { [] }
    var spokenName = "" { didSet { if spokenName != oldValue { NSAccessibility.post(element: self, notification: .titleChanged) } } }

    private let figure = CALayer()
    private let shade = CALayer()
    private var pressedAt: NSPoint?
    private var isDragging = false
    /// Empty room around the cell, in art pixels, for swinging and hearts.
    static let margin = 10

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for part in [shade, figure] {
            part.magnificationFilter = .nearest
            part.minificationFilter = .nearest
            part.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "hidden": NSNull(), "opacity": NSNull(), "anchorPoint": NSNull()]
            layer?.addSublayer(part)
        }
        shade.contents = Self.shadowImage
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: drawing

    struct Look: Equatable {
        var pixel: CGFloat
        var cell: CGSize
        var below: CGFloat
        var center: CGFloat
        var facesLeft: Bool
        var swing: CGFloat
        var squash: CGFloat
        var isHeld: Bool
        var showsShadow: Bool
    }

    private var look: Look?

    func show(_ image: CGImage?) { figure.contents = image }

    func layout(_ look: Look) {
        guard look != self.look else { return }
        self.look = look
        let p = look.pixel, margin = CGFloat(Self.margin) * p
        let size = CGSize(width: look.cell.width * p, height: look.cell.height * p)
        // The body turns around the hand that holds it, or around its feet.
        let anchor = CGPoint(x: look.center / look.cell.width, y: look.isHeld ? 0.86 : look.below / look.cell.height)
        figure.bounds = CGRect(origin: .zero, size: size)
        figure.anchorPoint = anchor
        figure.position = CGPoint(x: margin + anchor.x * size.width, y: margin + anchor.y * size.height)
        figure.transform = CATransform3DScale(
            CATransform3DMakeRotation(look.swing, 0, 0, 1), (look.facesLeft ? -1 : 1) * (2 - look.squash), look.squash, 1)
        shade.isHidden = !look.showsShadow
        shade.opacity = 0.22
        shade.bounds = CGRect(x: 0, y: 0, width: 26 * p, height: 3 * p)
        shade.position = CGPoint(x: margin + look.center * p, y: margin + (look.below - 0.5) * p)
        toolTip = nil
    }

    private static let shadowImage: CGImage? = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: 26, height: 3, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.23, green: 0.14, blue: 0.06, alpha: 1))
        context.fill([CGRect(x: 2, y: 0, width: 22, height: 3), CGRect(x: 0, y: 1, width: 26, height: 1)])
        return context.makeImage()
    }()

    enum Spark { case dust, heart }

    /// A few pixels that fly off and are gone after half a second. Drawn by the window server, not by the app.
    func scatter(_ spark: Spark) {
        guard let look, let layer else { return }
        let p = look.pixel, margin = CGFloat(Self.margin) * p
        let base = CGPoint(x: margin + look.center * p, y: margin + (spark == .dust ? look.below : 52) * p)
        for i in 0..<(spark == .dust ? 7 : 4) {
            let side = CGFloat(i) - (spark == .dust ? 3 : 1.5)
            let bit = CAShapeLayer()
            bit.path = spark == .dust ? CGPath(rect: CGRect(x: 0, y: 0, width: p * 1.5, height: p * 1.5), transform: nil) : Self.heart(p)
            bit.fillColor = spark == .dust
                ? CGColor(srgbRed: 0.54, green: 0.37, blue: 0.17, alpha: 1) : CGColor(srgbRed: 1, green: 0.35, blue: 0.42, alpha: 1)
            bit.opacity = 0
            layer.addSublayer(bit)
            let move = CAKeyframeAnimation(keyPath: "position")
            let rise = spark == .dust ? CGFloat(5 + i % 3 * 3) * p : CGFloat(16 + i % 2 * 5) * p
            let from = CGPoint(x: base.x + side * 5 * p, y: base.y)
            move.values = [
                from, CGPoint(x: from.x + side * 2.5 * p, y: from.y + rise),
                CGPoint(x: from.x + side * 4 * p, y: from.y + (spark == .dust ? 0 : rise * 1.3)),
            ].map(NSValue.init(point:))
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            let both = CAAnimationGroup()
            both.animations = [move, fade]
            both.duration = spark == .dust ? 0.5 : 0.9
            both.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 24)
            CATransaction.begin()
            CATransaction.setCompletionBlock { bit.removeFromSuperlayer() }
            bit.add(both, forKey: "fly")
            CATransaction.commit()
        }
    }

    private static func heart(_ p: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for (y, row) in ["..#..", ".###.", "#####", "#####", ".#.#."].enumerated() {
            for (x, mark) in row.enumerated() where mark == "#" {
                path.addRect(CGRect(x: CGFloat(x) * p, y: CGFloat(y) * p, width: p, height: p))
            }
        }
        return path
    }

    // MARK: hand

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { (isDragging ? NSCursor.closedHand : .openHand).set() }
    override func mouseMoved(with event: NSEvent) { onHand(.hover(NSEvent.mouseLocation.x, event.timestamp)) }
    override func mouseExited(with event: NSEvent) { onHand(.leave) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        pressedAt = NSEvent.mouseLocation
        isDragging = false
        onHand(.touch)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt else { return }
        let point = NSEvent.mouseLocation
        if !isDragging {
            guard hypot(point.x - pressedAt.x, point.y - pressedAt.y) > 5 else { return }
            isDragging = true
            NSCursor.closedHand.set()
            onHand(.press(pressedAt))
        }
        onHand(.drag(point, event.timestamp))
    }

    override func mouseUp(with event: NSEvent) {
        guard pressedAt != nil else { return }
        pressedAt = nil
        onHand(isDragging ? .release : .click)
        isDragging = false
        NSCursor.openHand.set()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menuItems().forEach(menu.addItem)
        return menu
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "+", "=": onHand(.bigger)
        case "-", "_": onHand(.smaller)
        case " ", "\r": onHand(.talk)
        case String(UnicodeScalar(NSLeftArrowFunctionKey).map(Character.init) ?? " "): onHand(.step(-90))
        case String(UnicodeScalar(NSRightArrowFunctionKey).map(Character.init) ?? " "): onHand(.step(90))
        case String(UnicodeScalar(NSUpArrowFunctionKey).map(Character.init) ?? " "): onHand(.hop)
        case "\u{1B}": onHand(.escape)
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { spokenName }
    override func accessibilityHelp() -> String? { t("Klik buat ngobrol. Tambah dan kurang buat ganti ukuran.") }
    override func accessibilityPerformPress() -> Bool {
        onHand(.talk)
        return true
    }
}
