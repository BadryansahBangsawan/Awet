import SwiftUI

/// Icon plus number. The name lives in the tip and in VoiceOver.
public struct Reading: View {
    private let icon: IconName
    private let label: String
    private let value: String
    private let detail: String
    @State private var hovering = false
    @FocusState private var focused: Bool

    public init(_ icon: IconName, _ label: String, _ value: String, detail: String = "") {
        self.icon = icon
        self.label = label
        self.value = value
        self.detail = detail
    }

    public var body: some View {
        HStack(spacing: 7) {
            Icon(icon, size: 17, color: hovering ? .ink : .ink2)
            Text(value).font(.reading).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                .contentTransition(.numericText())
        }
        .motion(Motion.snap, value: value)
        .padding(6)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .overlay { FocusRing(visible: focused, radius: 8) }
        .modifier(ReadingTip(title: "\(label) \(value)", detail: detail, focused: focused))
        .padding(-6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityValue(value)
        .accessibilityHint(detail)
    }
}

private struct ReadingTip: ViewModifier {
    let title: String
    let detail: String
    let focused: Bool
    func body(content: Content) -> some View {
        content.modifier(FocusForward(focused: focused)).tip(title, detail)
    }
}

private struct FocusForward: ViewModifier {
    let focused: Bool
    @Environment(\.showsFocus) private var showsFocus: Bool
    @Environment(\.tipFocus) private var tipFocus: (@MainActor (Bool) -> Void)?
    func body(content: Content) -> some View { content.onChange(of: focused && showsFocus) { tipFocus?(focused && showsFocus) } }
}

/// Readings spread over a white bar, 48 high.
public struct InfoStrip<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        EvenRow { content }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }
}

/// Readings in the pill of a room header, 36 high.
public struct InfoPill<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        HStack(spacing: 24) { content }
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(Color.card, in: Capsule(style: .circular))
    }
}

/// Equal space between items, none outside.
public struct EvenRow: Layout {
    public init() {}
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? sizes.reduce(0) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let free = bounds.width - sizes.reduce(0) { $0 + $1.width }
        let gap = subviews.count > 1 ? free / CGFloat(subviews.count - 1) : 0
        var x = bounds.minX
        for (view, size) in zip(subviews, sizes) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            x += size.width + gap
        }
    }
}
