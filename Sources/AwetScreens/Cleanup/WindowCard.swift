import AppKit
import AwetUI
import SwiftUI

extension View {
    /// `modalCard` of AwetUI is lost inside the shell: the shell's own card replaces the preference of its pages.
    /// Until that is fixed there, the card gets its own root above the window's content.
    func windowCard<Card: View>(
        isPresented: Binding<Bool>, width: CGFloat, @ViewBuilder card: @escaping () -> Card
    ) -> some View {
        accessibilityHidden(isPresented.wrappedValue)
            .background(WindowCardHost(isPresented: isPresented, width: width, card: card).frame(width: 0, height: 0))
    }
}

private struct WindowCardHost<Card: View>: NSViewRepresentable {
    let isPresented: Binding<Bool>
    let width: CGFloat
    let card: () -> Card
    @Environment(\.isStill) private var isStill: Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        let still = isStill, shown = isPresented, width = width, card = card
        anchor.content = shown.wrappedValue
            ? AnyView(AwetRoot(reduceMotion: still ? true : nil) {
                Color.clear.modalCard(isPresented: shown, width: width, card: card)
            })
            : nil
        anchor.refresh()
    }

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) {
        anchor.content = nil
        anchor.refresh()
    }

    final class Anchor: NSView {
        var content: AnyView?
        private var host: NSHostingView<AnyView>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            refresh()
        }

        func refresh() {
            // Beside the window's hosting view, not inside it: SwiftUI never draws a view added to its own.
            guard let content, let below = window?.contentView, let frameView = below.superview else {
                host?.removeFromSuperview()
                host = nil
                return
            }
            if let host {
                host.rootView = content
                return
            }
            let made = NSHostingView(rootView: content)
            made.frame = below.frame
            made.autoresizingMask = [.width, .height]
            made.safeAreaRegions = []
            frameView.addSubview(made, positioned: .above, relativeTo: below)
            host = made
            window?.makeFirstResponder(made)
        }
    }
}
