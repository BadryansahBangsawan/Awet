import AwetCore
import AwetUI
import SwiftUI

/// What is inside one kind. The same layout for every kind.
struct CleanDetail: View {
    let model: CleanModel
    let group: JunkGroup
    let area: CGSize
    @Environment(\.services) private var services: AppServices

    private var kind: JunkKind { group.kind }

    /// Apps first, then the rest, the largest first.
    private var items: [JunkItem] {
        group.items.sorted {
            ($0.bundleID == nil ? 1 : 0, -$0.bytes) < ($1.bundleID == nil ? 1 : 0, -$1.bytes)
        }
    }

    var body: some View {
        VStack(spacing: TileGrid.gap) {
            header
            if group.items.isEmpty {
                BigState(object: Vessel(.sparkles, size: 130, level: 88), title: t("Di sini udah bersih"))
            } else {
                list
                PillButton(t("Kuras"), icon: .brushCleaning, width: .infinity, height: 52) { model.ask([group]) }
                    .disabled(model.selected(in: group).isEmpty)
                    .keyboardShortcut(model.isConfirming ? nil : .defaultAction)
            }
        }
        .padding(.bottom, 17)
        .frame(width: area.width, height: area.height, alignment: .top)
        .onExitCommand { model.opened = nil }
        .background {
            Button("") { model.opened = nil }
                .keyboardShortcut(.cancelAction)
                .disabled(model.isConfirming)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var header: some View {
        ZStack {
            HStack {
                RoundButton(.chevronLeft, label: t("Kembali"), size: 36) { model.opened = nil }
                Spacer()
            }
            HStack(spacing: 9) {
                Icon(kind.icon, size: 20)
                Text(Fmt.bytes(group.bytes)).font(.value).foregroundStyle(Color.ink)
            }
            .tip("\(kind.title) \(Fmt.bytes(group.bytes))", kind.explanation)
        }
        .frame(height: 44)
    }

    private var list: some View {
        let width = min(220, ((area.width - TileGrid.gap * 2) / 3).rounded(.down))
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: TileGrid.gap), count: 3), spacing: TileGrid.gap) {
                ForEach(items) { item in tile(item, size: CGSize(width: width, height: 186)) }
            }
            .frame(width: area.width)
        }
        .scrollIndicators(.automatic)
        .frame(maxHeight: .infinity)
    }

    private func tile(_ item: JunkItem, size: CGSize) -> some View {
        let on = model.isOn(item, kind)
        let side: CGFloat = item.bundleID == nil ? 93 : 92
        let toggle = { model.set(!on, item, kind) }
        let hint = [item.note, item.method == .permanent ? t("Dihapus permanen") : t("Masuk Tong Sampah"), item.paths.first?.path]
            .compactMap { $0 }.joined(separator: "\n")
        return ShelfTile(
            Fmt.bytes(item.bytes), word: item.name, titleColor: on ? .ink : .ink2, size: size,
            objectSize: CGSize(width: side, height: side), label: "\(item.name), \(Fmt.bytes(item.bytes))", hint: hint,
            action: toggle
        ) {
            if let bundleID = item.bundleID {
                Jar(bundleID: bundleID, size: side, level: FillLevel.item(item.bytes), color: .sand2)
            } else {
                Vessel(vessel(item), size: side, level: FillLevel.item(item.bytes), color: kind.isPersonal ? .sand1 : .sand2)
            }
        } corner: {
            Tick(isOn: on, label: t("Centang %@", item.name)) { _ in toggle() }
        }
        .contextMenu {
            if let path = item.paths.first {
                Button(t("Tampilkan di Finder")) { services.spaceMap.reveal(path) }
            }
        }
    }

    private func vessel(_ item: JunkItem) -> VesselKind {
        guard kind == .cache else { return kind.vessel }
        if item.name == "macOS" { return .laptop }
        return item.name.localizedCaseInsensitiveContains("log") ? .scrollText : kind.vessel
    }
}
