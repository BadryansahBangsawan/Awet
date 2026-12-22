import AppKit
import SwiftUI

/// Lets files be dragged out of what it covers. A press without a drag is a click.
struct FileDrag: NSViewRepresentable {
    let files: [URL]
    var tip = ""
    var click: () -> Void = {}

    func makeNSView(context: Context) -> FileDragView { FileDragView() }
    func updateNSView(_ view: FileDragView, context: Context) {
        (view.files, view.click, view.toolTip) = (files, click, tip.isEmpty ? nil : tip)
    }
}

final class FileDragView: NSView, NSDraggingSource {
    var files: [URL] = []
    var click: () -> Void = {}
    private var pressed: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The words and the button for VoiceOver are on the row itself.
    override func isAccessibilityElement() -> Bool { false }
    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseUp(with event: NSEvent) {
        if pressed != nil { click() }
        pressed = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, !files.isEmpty else { return }
        let from = start.locationInWindow, to = event.locationInWindow
        guard hypot(to.x - from.x, to.y - from.y) > 4 else { return }
        pressed = nil
        let place = convert(from, from: nil)
        let items = files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            let step = CGFloat(min(index, 4)) * 4
            item.setDraggingFrame(CGRect(x: place.x - 16 + step, y: place.y - 16 - step, width: 32, height: 32), contents: FileKind.icon(file))
            return item
        }
        beginDraggingSession(with: items, event: start, source: self)
    }

    /// Never a move, and never a drop into the Trash: what happens to a file outside is a copy or a link.
    static let allowed: NSDragOperation = [.copy, .link]
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? Self.allowed : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { false }
}
