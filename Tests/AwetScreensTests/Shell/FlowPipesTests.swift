import AppKit
import SwiftUI
import Testing
@testable import AwetScreens

@MainActor
@Suite(.serialized)
struct FlowPipesTests {
    private func picture(_ view: NSView) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        return try #require(picture.tiffRepresentation)
    }

    @Test func everyChangeIsDrawn() throws {
        let motion = FlowMotion()
        motion.isStill = true
        motion.update(open: [true, true], reversed: [false, false])
        let view = NSHostingView(rootView: FlowPipes(geometry: FlowGeometry(width: 684, compact: false), motion: motion))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 684, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let open = try picture(view)
        motion.update(open: [true, false], reversed: [false, false])
        let closed = try picture(view)
        #expect(open != closed)
        motion.update(open: [true, true], reversed: [false, false])
        #expect(try picture(view) == open)
    }
}
