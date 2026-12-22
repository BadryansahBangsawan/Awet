import AppKit
import Observation
import SwiftUI
import Testing
@testable import AwetUI

@MainActor
@Suite(.serialized)
struct OverlayTests {
    private final class Seen {
        var cards = 0
        var pageIsEnabled: Bool?
    }
    private struct Probe: View {
        let seen: Seen
        @Environment(\.isEnabled) private var isEnabled: Bool
        var body: some View {
            let _ = seen.pageIsEnabled = isEnabled
            Color.clear
        }
    }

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

    /// Tab must not reach the page behind a card, also when the card is there from the first frame.
    @Test func thePageBehindACardIsDisabled() {
        let seen = Seen()
        let window = show(AwetRoot { Probe(seen: seen).modalCard(isPresented: .constant(true), width: 100) { Text("card") } })
        #expect(seen.pageIsEnabled == false)
        window.close()
    }

    @Observable
    final class Switch { var isOn = false }
    private struct Page: View {
        @Bindable var card: Switch
        let seen: Seen
        var body: some View { Probe(seen: seen).modalCard(isPresented: $card.isOn, width: 100) { Text("card") } }
    }

    @Test func thePageIsDisabledOnlyWhileTheCardIsOpen() {
        let seen = Seen(), card = Switch()
        let window = show(AwetRoot { Page(card: card, seen: seen) })
        #expect(seen.pageIsEnabled == true)
        card.isOn = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(seen.pageIsEnabled == false)
        card.isOn = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(seen.pageIsEnabled == true)
        window.close()
    }
}
