import AppKit
import Observation
import SwiftUI
import Testing
@testable import AwetUI

@MainActor
@Suite(.serialized)
struct TankTests {
    @Observable
    final class Model { var level = 20.0 }

    private struct Page: View {
        let model: Model
        var body: some View { Tank(level: model.level, label: "test").frame(width: 200, height: 200) }
    }

    /// The colour in the middle of the tank tells which side of the water line it is on.
    private func middle(_ view: NSView) throws -> NSColor {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        return try #require(picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    @Test func followsEveryChangeAtOnce() throws {
        let model = Model()
        let view = NSHostingView(rootView: Page(model: model).environment(\.isStill, true))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        for (step, (level, isWater)) in [(20.0, false), (80, true), (20, false), (80, true)].enumerated() {
            model.level = level
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            #expect(try (middle(view).brightnessComponent > 0.5) == isWater, "step \(step), level \(level)")
        }
    }
}
