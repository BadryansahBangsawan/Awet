import SwiftUI

/// A key that runs an action, with nothing to see or to read out.
struct KeyShortcut: View {
    let key: KeyboardShortcut?
    let action: () -> Void

    var body: some View {
        Button("", action: action)
            .keyboardShortcut(key)
            .buttonStyle(.plain)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
    }
}
