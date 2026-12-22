import SwiftUI

/// Spring feedback, focus ring and tip focus shared by every button. Use it for custom buttons too.
public struct AwetPress: ButtonStyle {
    private let radius: CGFloat
    private let hoverScale: CGFloat
    public init(radius: CGFloat = 12, hoverScale: CGFloat = 1.03) {
        self.radius = radius
        self.hoverScale = hoverScale
    }
    public func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, radius: radius, hoverScale: hoverScale)
    }
}

private struct PressBody: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let hoverScale: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled: Bool
    @Environment(\.isBehindCard) private var isBehindCard: Bool
    /// A card switches the whole page off; its scrim shows that, so buttons keep the look they had.
    @State private var looksEnabled = true
    @Environment(\.isFocused) private var isFocused: Bool
    @Environment(\.showsFocus) private var showsFocus: Bool
    @Environment(\.tipFocus) private var tipFocus: (@MainActor (Bool) -> Void)?

    var body: some View {
        configuration.label
            .environment(\.isHovered, hovering && isEnabled)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.94 : hovering && isEnabled ? hoverScale : 1)
            .opacity((isBehindCard ? looksEnabled : isEnabled) ? 1 : 0.45)
            .onChange(of: isEnabled, initial: true) { if !isBehindCard { looksEnabled = isEnabled } }
            .overlay { FocusRing(visible: isFocused, radius: radius) }
            .focusEffectDisabled()
            .onHover { hovering = $0 }
            .motion(Motion.snap, value: configuration.isPressed)
            .motion(Motion.snap, value: hovering)
            .onChange(of: isFocused && showsFocus) { tipFocus?(isFocused && showsFocus) }
    }
}

private struct HoverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside a button the pointer is over.
    public var isHovered: Bool {
        get { self[HoverKey.self] }
        set { self[HoverKey.self] = newValue }
    }
}

public enum ButtonLook: Sendable {
    /// Ink with an orange icon: the one main action.
    case primary
    /// Quiet, on a card.
    case inset
    /// Quiet, on the canvas.
    case card
    /// No fill until hovered.
    case bare
    /// On water or sand.
    case onWater

    var fill: Color {
        switch self {
        case .primary: .primaryFill
        case .inset: .inset
        case .card: .card
        case .bare: .canvas
        case .onWater: .onWater
        }
    }
    var text: Color {
        switch self {
        case .primary: .onPrimary
        case .onWater: .onTank
        default: .ink
        }
    }
    var icon: Color {
        switch self {
        case .primary: .primaryIcon
        case .onWater: .float
        default: .ink
        }
    }
}

/// Text button with an optional icon. `width` nil hugs the text; `.infinity` fills.
public struct PillButton: View {
    private let title: String
    private let icon: IconName?
    private let look: ButtonLook
    private let width: CGFloat?
    private let height: CGFloat
    private let isBusy: Bool
    private let action: () -> Void

    /// While `isBusy` the icon spins and clicks are ignored, so nothing is sent twice.
    public init(
        _ title: String, icon: IconName? = nil, look: ButtonLook = .primary, width: CGFloat? = nil, height: CGFloat = 46,
        isBusy: Bool = false, action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.look = look
        self.width = width
        self.height = height
        self.isBusy = isBusy
        self.action = action
    }

    public var body: some View {
        Button { if !isBusy { action() } } label: {
            HStack(spacing: height < 40 ? 7 : 9) {
                if isBusy {
                    Spinner(size: height < 40 ? 16 : 18, color: look.icon)
                } else if let icon {
                    Icon(icon, size: height < 40 ? 16 : 18, color: look.icon)
                }
                Text(title).font(.awet(height < 42 ? 13 : 14)).lineLimit(1)
            }
            .foregroundStyle(look.text)
            .padding(.horizontal, width == nil ? (height < 40 ? 16 : 20) : 0)
            .frame(maxWidth: width == .infinity ? .infinity : nil)
            .frame(width: width == .infinity ? nil : width, height: height)
            .background(look.fill, in: Capsule(style: .circular))
        }
        .buttonStyle(AwetPress(radius: height / 2, hoverScale: width.map { $0 > 300 } == true ? 1.01 : 1.03))
    }
}

/// Icon-only button. The label is required: it is the tip and the VoiceOver name.
public struct RoundButton: View {
    private let icon: IconName
    private let label: String
    private let detail: String
    private let size: CGFloat
    private let look: ButtonLook
    private let action: () -> Void

    public init(
        _ icon: IconName, label: String, detail: String = "", size: CGFloat = 36, look: ButtonLook = .card, action: @escaping () -> Void
    ) {
        self.icon = icon
        self.label = label
        self.detail = detail
        self.size = size
        self.look = look
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Icon(icon, size: (size * 0.47).rounded(), color: look.icon)
                .frame(width: size, height: size)
                .background(look.fill, in: Circle())
        }
        .buttonStyle(AwetPress(radius: size / 2, hoverScale: 1.08))
        .tip(label, detail)
    }
}
