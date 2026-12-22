import AwetUI
import SwiftUI

/// Left side of a list page: the object that shows the level, and the one answer below it.
struct PageHero<Object: View>: View {
    let value: String
    var detail: String?
    @ViewBuilder let object: Object

    var body: some View {
        VStack(spacing: 0) {
            object
            Capsule().fill(Ink.empty).frame(width: 112, height: 3)
            Text(value).font(.awet(26, .semibold)).foregroundStyle(Ink.text).padding(.top, 8)
                .contentTransition(.numericText())
            if let detail { Text(detail).font(.awet(12, .medium)).foregroundStyle(Ink.text2) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: 132)
        .accessibilityElement(children: .combine)
    }
}

/// A page with nothing to show yet: its object, empty, and one line.
struct EmptyObject: View {
    let kind: VesselKind
    let text: String
    init(_ kind: VesselKind, _ text: String) { (self.kind, self.text) = (kind, text) }

    var body: some View {
        VStack(spacing: 14) {
            IslandVessel(kind, size: 74, level: 0)
            Text(text).font(.awet(14, .medium)).foregroundStyle(Ink.text)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Rows beside the hero.
struct PageList<Item: Identifiable, Row: View>: View {
    let model: IslandModel
    let items: [Item]
    /// Rows that fit; more scroll.
    var visible = 4
    var takesKeys = true
    /// The first row's place among the keys, when something above it takes keys too.
    var firstKey = 0
    let open: (Item) -> Void
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.isStill) private var isStill

    var body: some View {
        Group {
            // A scroll view draws nothing into a picture.
            if isStill { rows(items.prefix(visible)) } else {
                ScrollViewReader { reader in
                    ScrollView(.vertical) { rows(items[...]) }
                        .scrollIndicators(.never)
                        .scrollBounceBehavior(.basedOnSize)
                        .onChange(of: model.keys.index) { _, index in if let index, index >= firstKey { reader.scrollTo(index - firstKey) } }
                }
            }
        }
        .frame(height: CGFloat(min(visible, items.count)) * 44 - 2)
        // More rows below: the last one fades.
        .mask(LinearGradient(
            stops: [.init(color: .black, location: 0.82), .init(color: .black.opacity(items.count > visible ? 0.25 : 1), location: 1)],
            startPoint: .top, endPoint: .bottom))
        .onAppear(perform: listen)
        .onChange(of: items.map(\.id)) { listen() }
        .onDisappear { model.keepsVerticalSwipe = false }
    }

    private func rows(_ items: ArraySlice<Item>) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item).environment(\.isChosen, model.keys.index == index + firstKey).id(index)
            }
        }
    }

    private func listen() {
        model.keepsVerticalSwipe = items.count > visible
        guard takesKeys else { return }
        let items = items, open = open
        model.keys.select(count: items.count) { if items.indices.contains($0) { open(items[$0]) } }
    }
}

private struct IsChosenKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The arrow keys stand on this row.
    var isChosen: Bool {
        get { self[IsChosenKey.self] }
        set { self[IsChosenKey.self] = newValue }
    }
}

/// One row: a mark, what it is, and one fact on the right. `extra` holds a second action of its own.
struct PageRow<Mark: View, Extra: View>: View {
    let title: String
    var detail: String?
    var fact: String?
    var tip: String
    /// A file that can be dragged out of the row.
    var dragged: URL?
    /// Names keep their ending, sentences their beginning.
    var cut = Text.TruncationMode.middle
    var markWidth: CGFloat = 24
    let action: () -> Void
    @ViewBuilder let mark: Mark
    @ViewBuilder let extra: Extra
    @State private var hovering = false
    @Environment(\.isStill) private var isStill
    @Environment(\.isChosen) private var isChosen

    var body: some View {
        HStack(spacing: 4) {
            press {
                HStack(spacing: 12) {
                    mark.frame(width: markWidth, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.awet(14, .semibold)).foregroundStyle(Ink.text).truncationMode(cut)
                        if let detail { Text(detail).font(.awet(12, .medium)).foregroundStyle(Ink.text2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let fact { Text(fact).font(.awet(13, .medium)).foregroundStyle(Ink.text2).fixedSize() }
                }
                .lineLimit(1)
                .frame(height: 42)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, detail, fact].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(tip)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
            .help(tip)
            extra
        }
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isChosen ? Ink.tank : hovering ? Ink.card : .clear))
        .onHover { hovering = $0 }
    }

    /// A button swallows the drag, so a row that can be dragged out listens for the click itself.
    @ViewBuilder
    private func press(@ViewBuilder _ content: () -> some View) -> some View {
        if let dragged {
            content().overlay { if !isStill { FileDrag(files: [dragged], tip: tip, click: action) } }
        } else {
            Button(action: action, label: content).buttonStyle(PressStyle())
        }
    }
}

extension PageRow where Extra == EmptyView {
    init(title: String, detail: String? = nil, fact: String? = nil, tip: String, action: @escaping () -> Void, @ViewBuilder mark: () -> Mark) {
        self.init(title: title, detail: detail, fact: fact, tip: tip, action: action, mark: mark) { EmptyView() }
    }
}

/// A pipe with water up to an orange float. `isLive` reports every move of the hand, otherwise only where it ends.
struct FloatPipe: View {
    let share: Double
    let label: String
    var isLive = false
    let set: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        GeometryReader { box in
            let shown = min(max(dragged ?? share, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.empty).frame(height: 12)
                Capsule().fill(Ink.water).frame(width: max(12, box.size.width * shown), height: 12)
                Circle().fill(Ink.float).frame(width: 20, height: 20).offset(x: (box.size.width - 20) * shown)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged {
                        let place = min(max($0.location.x / box.size.width, 0), 1)
                        dragged = place
                        if isLive { set(place) }
                    }
                    .onEnded {
                        set(min(max($0.location.x / box.size.width, 0), 1))
                        dragged = nil
                    })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Words.percent(share))
        .accessibilityAdjustableAction { set(min(max(share + ($0 == .increment ? 0.05 : -0.05), 0), 1)) }
    }
}
