import SwiftUI

public struct TabItem<ID: Hashable>: Identifiable {
    public var id: ID
    public var title: String
    public var icon: IconName
    public init(_ id: ID, _ title: String, _ icon: IconName) {
        self.id = id
        self.title = title
        self.icon = icon
    }
}

/// Icons only; the open tab also shows its name in a pill that slides over.
public struct IconTabs<ID: Hashable>: View {
    private let items: [TabItem<ID>]
    @Binding private var selection: ID
    @Namespace private var space

    public init(_ items: [TabItem<ID>], selection: Binding<ID>) {
        self.items = items
        _selection = selection
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in tab(item) }
        }
        .padding(3)
        .frame(height: 36)
        .background(Color.card, in: Capsule(style: .circular))
        .motion(Motion.slide, value: selection)
        .accessibilityElement(children: .contain)
    }

    private func tab(_ item: TabItem<ID>) -> some View {
        let on: Bool = item.id == selection
        return Button { selection = item.id } label: {
            HStack(spacing: 7) {
                Icon(item.icon, size: on ? 16 : 17, color: on ? .primaryIcon : .ink)
                if on { Text(item.title).font(.tab).foregroundStyle(Color.onPrimary).fixedSize() }
            }
            .padding(.horizontal, on ? 13 : 0)
            .frame(width: on ? nil : 42, height: 30)
            .background {
                if on { Capsule(style: .circular).fill(Color.primaryFill).matchedGeometryEffect(id: "pill", in: space) }
            }
        }
        .buttonStyle(AwetPress(radius: 15, hoverScale: on ? 1 : 1.08))
        .tip(item.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Short words or numbers in a row: days, ranges. One or several can be on.
public struct ChoiceBar<ID: Hashable>: View {
    public struct Item: Identifiable {
        public var id: ID
        public var text: String
        public var icon: IconName?
        public var label: String
        /// `label` is the full word for VoiceOver ("Senin" for "Sen").
        public init(_ id: ID, _ text: String, icon: IconName? = nil, label: String? = nil) {
            self.id = id
            self.text = text
            self.icon = icon
            self.label = label ?? text
        }
    }
    private let items: [Item]
    private let selected: Set<ID>
    private let onTap: (ID) -> Void
    @Namespace private var space

    public init(_ items: [Item], selected: Set<ID>, onTap: @escaping (ID) -> Void) {
        self.items = items
        self.selected = selected
        self.onTap = onTap
    }

    public init(_ items: [Item], selection: Binding<ID>) {
        self.init(items, selected: [selection.wrappedValue]) { selection.wrappedValue = $0 }
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in choice(item) }
        }
        .padding(3)
        .frame(height: 32)
        .background(Color.card, in: Capsule(style: .circular))
        .motion(Motion.slide, value: selected)
        .accessibilityElement(children: .contain)
    }

    private func choice(_ item: Item) -> some View {
        let on: Bool = selected.contains(item.id)
        // With one choice the pill slides; with several each has its own.
        let pill: AnyHashable = selected.count > 1 ? AnyHashable(item.id) : AnyHashable("pill")
        return Button { onTap(item.id) } label: {
            Group {
                if let icon = item.icon { Icon(icon, size: 15) } else { Text(item.text).font(.tab).fixedSize() }
            }
            .foregroundStyle(on ? Color.onPrimary : .ink)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background {
                if on { Capsule(style: .circular).fill(Color.primaryFill).matchedGeometryEffect(id: pill, in: space) }
            }
        }
        .buttonStyle(AwetPress(radius: 13))
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
