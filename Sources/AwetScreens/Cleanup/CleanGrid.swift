import AwetCore
import AwetUI
import SwiftUI

/// Eight objects on shelves and the round main action.
struct CleanGrid: View {
    let model: CleanModel
    let area: CGSize
    let shakes: [JunkKind: Int]
    /// A kind was ticked (true) or unticked.
    let send: (JunkKind, Bool) -> Void
    let rescan: () -> Void
    @Environment(\.services) private var services: AppServices

    private var service: any CleanupService { services.cleanup }

    static func layout(_ area: CGSize) -> TileGrid { TileGrid(area: area, rows: 3, count: 9) }

    var body: some View {
        let grid = Self.layout(area)
        ZStack(alignment: .topLeading) {
            ForEach(Array(service.groups.enumerated()), id: \.element.id) { index, group in
                tile(group, size: grid.tile)
                    .offset(x: grid.origin(index).x, y: grid.origin(index).y)
            }
            hero(size: grid.tile)
                .offset(x: grid.origin(8).x, y: grid.origin(8).y)
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    private func shownBytes(_ group: JunkGroup) -> Int64 {
        guard model.isCleaning else { return group.bytes }
        return max(0, (model.startBytes[group.kind] ?? group.bytes) - (model.drained[group.kind] ?? 0))
    }

    private func tile(_ group: JunkGroup, size: CGSize) -> some View {
        let kind = group.kind
        let bytes = shownBytes(group)
        let selected = model.selected(in: group)
        let locked = group.state == .needsDiskAccess
        let known = group.state == .ready || (group.state == .scanning && bytes > 0)
        let on = !selected.isEmpty || model.isCleaning
        let isMissingFolder = kind == .project && group.state == .ready && service.projectFolders.isEmpty
        // Project folders are still being read while the rest can be used already.
        let isReading = group.state == .scanning && !service.isScanning
        let title = locked ? t("Perlu izin") : isMissingFolder ? t("Pilih folder") : isReading ? t("Lagi dicari...") : known ? (bytes > 0 ? Fmt.bytes(bytes) : "0 GB") : ""
        let action: (() -> Void)? =
            model.isCleaning ? nil
            : locked ? { Task { await services.askDisk() } }
            : group.state == .ready ? { model.opened = kind } : nil
        return ShelfTile(
            title, word: known || locked || isReading ? kind.title : "",
            titleColor: on || service.isScanning ? .ink : .ink2, size: size, objectSize: CGSize(width: 93, height: 93),
            label: [kind.title, title].filter { !$0.isEmpty }.joined(separator: ", "),
            hint: locked ? services.diskNeedsReopen ? t("Buka ulang Awet") : t("Buka Setelan Mac buat kasih akses disk") : kind.explanation, action: action
        ) {
            Vessel(kind.vessel, size: 93, level: known ? FillLevel.tile(bytes) : 0, color: kind.sand)
                .shake(shakes[kind] ?? 0)
        } corner: {
            corner(group, selected: selected)
        }
    }

    @ViewBuilder private func corner(_ group: JunkGroup, selected: [JunkItem]) -> some View {
        if group.state == .needsDiskAccess {
            Icon(.lock, size: 18, color: .floatText)
        } else if group.state == .scanning {
            Spinner(size: 19)
        } else if service.isScanning {
            switch group.state {
            case .ready: Icon(.check, size: 20, color: .waterText).accessibilityLabel(t("Selesai dicari"))
            default: EmptyView()
            }
        } else if !model.isCleaning, group.state == .ready, !group.items.isEmpty {
            let all = selected.count == group.items.count
            Tick(isOn: all, label: t("Centang %@", group.kind.title)) { on in
                model.setAll(on, group)
                send(group.kind, on)
            }
            .overlay {
                if !all && !selected.isEmpty {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .circular).fill(Color.primaryFill)
                        Icon(.minus, size: 12, color: .primaryIcon)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func hero(size: CGSize) -> some View {
        let nothing = model.selected(in: service.groups).isEmpty
        if service.isScanning {
            HeroTile(t("Berhenti"), icon: .x, size: size) { service.cancelScan() }
        } else if nothing && !model.isCleaning && service.groups.contains(where: { $0.state == .waiting }) {
            HeroTile(t("Cari lagi"), icon: .refreshCw, size: size, action: rescan)
        } else {
            HeroTile(t("Kuras"), icon: .brushCleaning, size: size, isBusy: model.isCleaning) { model.ask(service.groups) }
                .disabled(nothing && !model.isCleaning)
                .keyboardShortcut(model.isConfirming ? nil : .defaultAction)
        }
    }
}
