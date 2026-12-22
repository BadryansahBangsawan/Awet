import AwetCore
import AwetUI
import SwiftUI

struct BubbleView: View {
    let chat: ChatModel
    var tail: BubblePlacement.Tail?
    static let textWidth: CGFloat = 280
    /// Longer answers scroll.
    private static let longText = 360

    var body: some View {
        content
            .padding(.horizontal, 20).padding(.vertical, 15)
            .frame(minWidth: 72)
            .padding(PixelFrame.margin)
            .background(PixelFrame(tail: tail))
            .environment(\.colorScheme, .light)
            .fixedSize()
    }

    @ViewBuilder
    private var content: some View {
        if let bubble = chat.bubble, !bubble.setups.isEmpty {
            SetupChoices(bubble: bubble)
        } else if let bubble = chat.bubble {
            VStack(alignment: .leading, spacing: 12) {
                if bubble.text.count > Self.longText {
                    ScrollView { words(bubble).frame(width: Self.textWidth, alignment: .leading) }
                        .frame(width: Self.textWidth + 8, height: 210)
                        .defaultScrollAnchor(bubble.isOpenEnded ? .bottom : .top)
                } else {
                    Wrapped(width: Self.textWidth) { words(bubble) }
                }
                if !bubble.logos.isEmpty { SetupLogos(apps: bubble.logos, size: 24, spacing: 8) }
                if !bubble.actions.isEmpty { buttons(bubble.actions).opacity(chat.isTalking ? 0 : 1).disabled(chat.isTalking) }
            }
        } else {
            ThinkingDots()
        }
    }

    /// The whole text is laid out from the start; letters that are not spoken yet are clear, so lines never jump.
    private func words(_ bubble: Bubble) -> some View {
        var text = AttributedString(bubble.text)
        if chat.typed < bubble.text.count {
            let split = text.index(text.startIndex, offsetByCharacters: chat.typed)
            text[split...].foregroundColor = .clear
        }
        return Text(text).font(.awet(16, .semibold)).foregroundStyle(Ink.onWater).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(bubble.text)
    }

    private func buttons(_ actions: [BubbleAction]) -> some View {
        HStack(spacing: 8) {
            ForEach(actions) { action in
                Button(action: action.run) {
                    Text(action.title).font(.awet(14, .semibold))
                        .foregroundStyle(action.isPrimary ? Ink.paper : Ink.onWater)
                        .padding(.horizontal, 18).frame(minWidth: 84, minHeight: 36)
                        .background(action.isPrimary ? Ink.onWater : Ink.paper2)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

/// Wraps at `width` and is as tall as the wrapped lines. A `maxWidth` frame inside `fixedSize` measures one line, so
/// the bubble's window came out too short for two.
private struct Wrapped: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}

private struct ThinkingDots: View {
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isStill || reduceMotion { dots(-1) } else {
            TimelineView(.periodic(from: .now, by: 0.18)) { dots(Int($0.date.timeIntervalSinceReferenceDate / 0.18) % 5) }
        }
    }

    private func dots(_ high: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { Rectangle().fill(Ink.onWater).frame(width: 8, height: 8).offset(y: $0 == high ? -4 : 0) }
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel(t("Lagi mikir"))
    }
}
