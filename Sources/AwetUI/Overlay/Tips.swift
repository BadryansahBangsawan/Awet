import SwiftUI

/// The hover tip of the design: what a thing is, plus one line of explanation.
/// The same words become the VoiceOver label and hint.
@MainActor
@Observable
final class TipCenter {
    struct Tip: Equatable {
        var owner: UUID
        var title: String
        var detail: String
        var frame: CGRect
    }
    private(set) var tip: Tip?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    func show(_ tip: Tip, after delay: Duration) {
        waiting?.cancel()
        // Moving from one icon to the next shows the next tip at once.
        if self.tip != nil || delay == .zero { self.tip = tip; return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.tip = tip
        }
    }

    func hide(_ owner: UUID) {
        waiting?.cancel()
        if tip?.owner == owner { tip = nil }
    }

    func hideAll() {
        waiting?.cancel()
        tip = nil
    }
}

private struct TipCenterKey: EnvironmentKey { static let defaultValue: TipCenter? = nil }
private struct TipFocusKey: EnvironmentKey { static let defaultValue: (@MainActor (Bool) -> Void)? = nil }

extension EnvironmentValues {
    var tipCenter: TipCenter? {
        get { self[TipCenterKey.self] }
        set { self[TipCenterKey.self] = newValue }
    }
    /// Lets the button inside a tip report keyboard focus.
    var tipFocus: (@MainActor (Bool) -> Void)? {
        get { self[TipFocusKey.self] }
        set { self[TipFocusKey.self] = newValue }
    }
}

extension View {
    /// Tip on hover and on keyboard focus; label and hint for VoiceOver.
    public func tip(_ title: String, _ detail: String = "") -> some View {
        modifier(TipModifier(title: title, detail: detail))
    }
}

private struct TipModifier: ViewModifier {
    let title: String
    let detail: String
    @State private var id = UUID()
    @State private var frame: CGRect = .zero
    @Environment(\.tipCenter) private var center: TipCenter?

    func body(content: Content) -> some View {
        content
            .environment(\.tipFocus) { focused in focused ? show(after: .zero) : center?.hide(id) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(AwetRoot<EmptyView>.space)) } action: { frame = $0 }
            .onHover { $0 ? show(after: .milliseconds(450)) : center?.hide(id) }
            .onDisappear { center?.hide(id) }
            .accessibilityLabel(title)
            .accessibilityHint(detail)
    }

    private func show(after delay: Duration) {
        center?.show(TipCenter.Tip(owner: id, title: title, detail: detail, frame: frame), after: delay)
    }
}

/// Draws the current tip under its owner, or above it when there is no room.
struct TipLayer: View {
    let center: TipCenter
    let bounds: CGSize
    @State private var size: CGSize = .zero

    var body: some View {
        if let tip = center.tip {
            TipCard(title: tip.title, detail: tip.detail)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .position(place(tip.frame))
                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func place(_ owner: CGRect) -> CGPoint {
        let half = size.width / 2
        let x = min(bounds.width - half - 8, max(half + 8, owner.midX))
        let below = owner.maxY + 8 + size.height / 2
        let fits = below + size.height / 2 < bounds.height - 6
        return CGPoint(x: x, y: fits ? below : owner.minY - 8 - size.height / 2)
    }
}

public struct TipCard: View {
    let title: String
    let detail: String
    public init(title: String, detail: String = "") {
        self.title = title
        self.detail = detail
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body13)
            if !detail.isEmpty { Text(detail).font(.caption).fixedSize(horizontal: false, vertical: true) }
        }
        .foregroundStyle(Color.onPrimary)
        .frame(maxWidth: detail.isEmpty ? nil : 174, alignment: .leading)
        .padding(11)
        .background(Color.primaryFill, in: RoundedRectangle(cornerRadius: 12, style: .circular))
        .fixedSize(horizontal: detail.isEmpty, vertical: true)
    }
}
