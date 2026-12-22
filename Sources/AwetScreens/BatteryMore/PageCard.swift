import AwetUI
import SwiftUI

extension View {
    /// A card over the page, for a page inside the shell. Stands in for `modalCard`: the shell's own search card
    /// replaces the preference of anything below it, so a page's `modalCard` is never drawn there.
    /// The rail and the header row stay above this scrim.
    func pageCard<Card: View>(
        isPresented: Binding<Bool>, width: CGFloat, top: CGFloat? = nil, @ViewBuilder card: @escaping () -> Card
    ) -> some View {
        modifier(PageCard(isPresented: isPresented, width: width, top: top, card: card))
    }
}

private struct PageCard<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    let width: CGFloat
    let top: CGFloat?
    let card: () -> Card
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @FocusState private var cardFocused: Bool

    func body(content: Content) -> some View {
        content
            .disabled(isPresented)
            .accessibilityHidden(isPresented)
            .overlay(alignment: .topLeading) { layer }
    }

    private var layer: some View {
        // The page starts 108 from the left and 62 from the top of a window that is 124 wider and 76 taller.
        let window = CGSize(width: roomSize.width + 124, height: roomSize.height + 76)
        return ZStack {
            if isPresented {
                Color.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { isPresented = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                card()
                    .padding(18)
                    .frame(width: width)
                    .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.modalRadius, style: .circular))
                    .contentShape(RoundedRectangle(cornerRadius: Metrics.modalRadius, style: .circular))
                    .padding(.top, top ?? 0)
                    .frame(maxHeight: .infinity, alignment: top == nil ? .center : .top)
                    .accessibilityAddTraits(.isModal)
                    // Disabling the page leaves its focused view focused; Return would still act on it.
                    .focusable()
                    .focused($cardFocused)
                    .focusEffectDisabled()
                    .onAppear { cardFocused = true }
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                Button("") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: window.width, height: window.height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .circular))
        .offset(x: -108, y: -62)
        .animation(isStill ? nil : Motion.card, value: isPresented)
    }
}
