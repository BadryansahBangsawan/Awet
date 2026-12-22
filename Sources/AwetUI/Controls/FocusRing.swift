import SwiftUI

/// The one focus mark of the app. Shown only while the keyboard moves the focus, never after a click.
public struct FocusRing: View {
    let visible: Bool
    let radius: CGFloat
    let color: Color
    @Environment(\.showsFocus) private var showsFocus: Bool
    public init(visible: Bool, radius: CGFloat, color: Color = .float) {
        self.visible = visible
        self.radius = radius
        self.color = color
    }
    public var body: some View {
        if visible, showsFocus {
            RoundedRectangle(cornerRadius: radius + 3, style: .circular)
                .strokeBorder(color, lineWidth: 2.5)
                .padding(-4)
                .allowsHitTesting(false)
        }
    }
}

private struct ShowsFocusKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set by `AwetRoot` when Tab or an arrow key was the last input.
    var showsFocus: Bool {
        get { self[ShowsFocusKey.self] }
        set { self[ShowsFocusKey.self] = newValue }
    }
}
