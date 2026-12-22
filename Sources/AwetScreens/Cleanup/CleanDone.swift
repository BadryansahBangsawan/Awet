import AwetCore
import AwetUI
import SwiftUI

/// What was drained, with a way to bring back what went to the Trash.
struct CleanDone: View {
    let model: CleanModel
    let area: CGSize
    let rescan: () -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let outcomes = model.report?.ordered ?? []
        let rows = outcomes.count < 6 ? 2 : 3
        let grid = TileGrid(area: area, rows: rows, count: outcomes.count + 1)
        ZStack(alignment: .topLeading) {
            ForEach(Array(outcomes.enumerated()), id: \.element.id) { index, outcome in
                tile(outcome, size: grid.tile, object: rows == 2 ? 120 : 93)
                    .offset(x: grid.origin(index).x, y: grid.origin(index).y)
            }
            hero(size: grid.tile, hasTrash: (model.report?.trashedBytes ?? 0) > 0)
                .offset(x: grid.origin(outcomes.count).x, y: grid.origin(outcomes.count).y)
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    private func tile(_ outcome: CleanReport.Outcome, size: CGSize, object: CGFloat) -> some View {
        let kind = outcome.kind
        let trashed = outcome.trashed.bytes
        let canPutBack = model.report?.restorable(kind) != nil
        let inTrash = trashed > 0 && !outcome.restored
        let hint =
            outcome.restored ? t("Udah dibalikin ke tempatnya")
            : trashed > 0 ? t("%@ di Tong Sampah", Fmt.bytes(trashed))
            : t("Dihapus permanen")
        return ShelfTile(
            Fmt.bytes(outcome.bytes), word: kind.title, size: size, objectSize: CGSize(width: object, height: object),
            label: "\(kind.title), \(Fmt.bytes(outcome.bytes))", hint: hint
        ) {
            Vessel(
                kind.vessel, size: object, level: inTrash || outcome.restored ? FillLevel.tile(outcome.bytes) : 0,
                color: inTrash || outcome.restored ? kind.sand : .water)
        } corner: {
            if model.restoring.contains(kind) {
                Spinner(size: 19)
            } else if inTrash && canPutBack {
                RoundButton(.undo2, label: t("Balikin %@", kind.title), size: 28, look: .inset) {
                    Task { await model.putBack(kind, services.cleanup) }
                }
                .padding(.leading, -5)
            } else if !outcome.restored {
                Icon(.check, size: 20, color: .waterText).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .tip("\(kind.title) \(Fmt.bytes(outcome.bytes))", hint)
    }

    @ViewBuilder private func hero(size: CGSize, hasTrash: Bool) -> some View {
        if hasTrash {
            HeroTile(t("Buka"), icon: .trash2, size: size) {
                if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first {
                    services.spaceMap.reveal(trash)
                }
            }
        } else {
            HeroTile(t("Beres"), icon: .check, size: size) {
                model.finish()
                rescan()
            }
        }
    }
}
