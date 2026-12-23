import AppKit
import SwiftUI

/// The bubble and the chat field, each in its own small panel so everything around them stays clickable.
@MainActor
final class TalkWindows {
    private let chat: ChatModel
    private let level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    private var bubble: (panel: CompanionPanel, host: NSHostingView<BubbleView>)?
    private var field: CompanionPanel?
    private var tail: BubblePlacement.Tail?
    var dress: (NSPanel) -> Void = { _ in }

    init(chat: ChatModel) { self.chat = chat }

    /// Puts both where they belong. Panels exist only while they are shown.
    func update(mascot: CGRect, area: CGRect, island: CGRect?) {
        var blocked: CGRect?
        if chat.isFieldOpen {
            let frame = BubblePlacement.field(FieldView.size, mascot: mascot, area: area)
            blocked = frame
            let panel = field ?? makeField()
            panel.setFrame(frame, display: true)
            if field == nil {
                field = panel
                panel.makeKeyAndOrderFront(nil)
            }
        } else if let panel = field {
            field = nil
            panel.orderOut(nil)
            panel.close()
        }
        guard chat.isVisible else { return hideBubble() }
        let shown = bubble ?? makeBubble()
        let inset = PixelFrame.margin
        let fitting = shown.host.fittingSize
        let size = CGSize(width: fitting.width - inset * 2, height: fitting.height - inset * 2)
        let place = BubblePlacement.bubble(size, mascot: mascot, area: area, island: island, blocked: blocked)
        if tail != place.tail {
            tail = place.tail
            shown.host.rootView = BubbleView(chat: chat, tail: place.tail)
        }
        shown.panel.setFrame(place.frame.insetBy(dx: -inset, dy: -inset).integral, display: true)
        if bubble == nil {
            bubble = shown
            appear(shown.panel)
        }
    }

    func close() {
        field?.close()
        field = nil
        hideBubble()
    }

    private func hideBubble() {
        bubble?.panel.close()
        bubble = nil
        tail = nil
    }

    private func makeField() -> CompanionPanel {
        let panel = CompanionPanel(level: level, behaviour: [.canJoinAllSpaces, .stationary, .ignoresCycle])
        panel.takesKeys = true
        panel.contentView = NSHostingView(rootView: FieldView(chat: chat))
        dress(panel)
        return panel
    }

    private func makeBubble() -> (CompanionPanel, NSHostingView<BubbleView>) {
        let panel = CompanionPanel(level: level, behaviour: [.canJoinAllSpaces, .stationary, .ignoresCycle])
        let host = NSHostingView(rootView: BubbleView(chat: chat, tail: nil))
        panel.contentView = host
        dress(panel)
        return (panel, host)
    }

    private func appear(_ panel: NSPanel) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = still ? 1 : 0
        panel.orderFrontRegardless()
        guard !still else { return }
        let end = panel.frame
        panel.setFrameOrigin(NSPoint(x: end.minX, y: end.minY - 8))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.4, 0.4, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(end.origin)
        }
    }
}
