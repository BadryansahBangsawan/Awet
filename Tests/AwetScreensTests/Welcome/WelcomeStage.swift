import AppKit
import AwetCore
import AwetUI
import SwiftUI
@testable import AwetScreens

/// A window off the screen that takes real keys and clicks, for the first run and the search card.
@MainActor
struct WelcomeStage {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }
    let window: NSWindow

    init(_ view: some View) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Metrics.windowSize)
        host.safeAreaRegions = []
        window = KeyWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
    }

    func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Waits for something that takes as long as the Mac is busy. The test itself still checks the outcome.
    func until(_ condition: () -> Bool) async {
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while !condition(), clock.now < end { await rest(0.02) }
    }

    /// Keys sent before the text field has the focus are lost.
    func fieldIsReady() async { await until { window.firstResponder is NSText } }

    /// `x` and `y` count from the top left, as in the design.
    func click(_ x: CGFloat, _ y: CGFloat) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: Metrics.windowSize.height - y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return }
            window.sendEvent(event)
            await rest(0.03)
        }
        await rest(0.15)
    }

    enum Key: UInt16 {
        case returnKey = 36, tab = 48, escape = 53, left = 123, right = 124, down = 125, up = 126
        var text: String {
            switch self {
            case .returnKey: "\r"
            case .tab: "\t"
            case .escape: "\u{1B}"
            case .left: "\u{F702}"
            case .right: "\u{F703}"
            case .down: "\u{F701}"
            case .up: "\u{F700}"
            }
        }
        var flags: NSEvent.ModifierFlags { rawValue >= 123 ? [.numericPad, .function] : [] }
    }

    func press(_ key: Key, shift: Bool = false) async {
        await send(key.text, code: key.rawValue, flags: shift ? key.flags.union(.shift) : key.flags)
    }

    func type(_ text: String) async {
        for letter in text { await send(String(letter), code: 0, flags: []) }
    }

    private func send(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags) async {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
            keyCode: code)
        else { return }
        // The app offers a key to the shortcuts first; without a running app the test does the same.
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        await rest(0.12)
    }

    /// What the window draws now, at 1x. A narrow strip from the left edge is much quicker than the whole window.
    func picture(width: CGFloat = Metrics.windowSize.width) -> NSBitmapImageRep? {
        let part = CGRect(x: 0, y: 0, width: width, height: Metrics.windowSize.height)
        guard let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: part) else { return nil }
        view.cacheDisplay(in: part, to: image)
        return image
    }
}

extension NSBitmapImageRep {
    /// Red, green and blue at a point of the design, 0...255.
    func color(_ x: CGFloat, _ y: CGFloat) -> [Int] {
        let scale = CGFloat(pixelsWide) / size.width
        guard let color = colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return [] }
        return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
    }
}
