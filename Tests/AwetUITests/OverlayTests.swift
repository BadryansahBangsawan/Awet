import AppKit
import SwiftUI
import Testing
@testable import AwetUI

@MainActor
@Suite(.serialized)
struct OverlayTests {
    private final class Seen { var cards = 0 }

    private func show(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return window
    }

    /// The shell puts its search card around every page, closed. The page's own card must still come through.
    @Test func aCardInsideAClosedCardIsShown() {
        let seen = Seen()
        let window = show(
            Color.clear
                .modalCard(isPresented: .constant(true), width: 100) { Text("page") }
                .padding(1)
                .modalCard(isPresented: .constant(false), width: 100) { Text("search") }
                .overlayPreferenceValue(ModalKey.self) { items in
                    let _ = seen.cards = items.count
                    Color.clear
                })
        #expect(seen.cards == 1)
        window.close()
    }
}
