import AppKit
import Testing

@testable import AwetApp

@MainActor
@Suite struct WindowLightsTests {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 808, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        return window
    }

    /// Centre of the close button, from the top left of the window.
    private func centre(_ window: NSWindow) throws -> CGPoint {
        let close = try #require(window.standardWindowButton(.closeButton))
        let frame = close.convert(close.bounds, to: nil)
        return CGPoint(x: frame.midX, y: window.frame.height - frame.midY)
    }

    @Test func theLightsStayOnTheRail() throws {
        let window = makeWindow()
        let lights = WindowLights(window)
        #expect(try centre(window) == CGPoint(x: 32, y: 27.5))

        window.appearance = NSAppearance(named: .aqua)
        window.layoutIfNeeded()
        #expect(try centre(window) == CGPoint(x: 32, y: 27.5))

        window.setContentSize(CGSize(width: 1000, height: 700))
        window.layoutIfNeeded()
        #expect(try centre(window) == CGPoint(x: 32, y: 27.5))
        withExtendedLifetime(lights) { window.close() }
    }
}
