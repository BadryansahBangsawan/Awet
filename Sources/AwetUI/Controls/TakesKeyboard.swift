import AppKit
import SwiftUI

extension View {
    /// Puts the cursor in this text field when it appears. `FocusState` in `onAppear` is not enough: SwiftUI drops the
    /// request when nothing in the window has the focus, as after a click on the rail, and still reports it as given.
    public func takesKeyboard(_ isOn: Bool = true) -> some View {
        background { if isOn { KeyboardTaker().accessibilityHidden(true) } }
    }
}

private struct KeyboardTaker: NSViewRepresentable {
    func makeNSView(context: Context) -> TakerView { TakerView() }
    func updateNSView(_ view: TakerView, context: Context) {}
}

private final class TakerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        Task { [weak self] in
            // The field joins the window a few frames after this view, and the card's animation can take the focus back
            // once. Done when the field has kept it for five frames.
            var kept = 0
            for _ in 0..<40 where kept < 5 {
                guard let self, let window = self.window else { return }
                if let field = self.field {
                    if field.currentEditor() == nil { kept = 0; window.makeFirstResponder(field) } else { kept += 1 }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// The text field this view lies behind. SwiftUI puts all fields of a window side by side, also those of the page
    /// under a card, so the place tells them apart.
    private var field: NSTextField? {
        guard let content = window?.contentView else { return nil }
        let place = convert(bounds, to: nil)
        func overlap(_ field: NSTextField) -> CGFloat {
            let shared = field.convert(field.bounds, to: nil).intersection(place)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return Self.fields(in: content).map { ($0, overlap($0)) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }

    private static func fields(in view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField { return field.isEditable ? [field] : [] }
        return view.subviews.flatMap(fields)
    }
}
