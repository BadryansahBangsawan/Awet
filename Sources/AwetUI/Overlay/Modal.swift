import SwiftUI

struct ModalItem: Identifiable {
    let id: UUID
    let view: AnyView
    /// Distance from the top of the window; nil centres the card.
    let top: CGFloat?
    let dismiss: @MainActor () -> Void
}

struct ModalKey: PreferenceKey {
    static let defaultValue: [ModalItem] = []
    static func reduce(value: inout [ModalItem], nextValue: () -> [ModalItem]) { value += nextValue() }
}

private struct BehindCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True for the page while a card is open above it.
    var isBehindCard: Bool {
        get { self[BehindCardKey.self] }
        set { self[BehindCardKey.self] = newValue }
    }
}

extension View {
    /// A card over the whole window, rail included. Escape or a click outside closes it.
    /// `width` includes the padding.
    public func modalCard<Card: View>(
        isPresented: Binding<Bool>, width: CGFloat, padding: CGFloat = 18, radius: CGFloat = 22, top: CGFloat? = nil,
        @ViewBuilder card: @escaping () -> Card
    ) -> some View {
        modifier(ModalSource(isPresented: isPresented, width: width, padding: padding, radius: radius, top: top, card: card))
    }
}

private struct ModalSource<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    let width: CGFloat
    let padding: CGFloat
    let radius: CGFloat
    let top: CGFloat?
    let card: () -> Card
    @State private var id = UUID()

    func body(content: Content) -> some View {
        // Adds to what the content already asked for: `preference` would drop the cards of every view inside.
        content.transformPreference(ModalKey.self) { if isPresented { $0.append(item) } }
    }

    private var item: ModalItem {
        let view = card()
            .padding(padding)
            .frame(width: width)
            .background(Color.card, in: RoundedRectangle(cornerRadius: radius, style: .circular))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .circular))
        return ModalItem(id: id, view: AnyView(view), top: top) { isPresented = false }
    }
}

struct ModalLayer: View {
    let items: [ModalItem]
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        ZStack {
            if let top = items.last {
                Color.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { top.dismiss() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                top.view
                    .padding(.top, top.top ?? 0)
                    .frame(maxHeight: .infinity, alignment: top.top == nil ? .center : .top)
                    .id(top.id)
                    .accessibilityAddTraits(.isModal)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                Button("") { top.dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .animation(isStill ? nil : Motion.card, value: items.last?.id)
    }
}
