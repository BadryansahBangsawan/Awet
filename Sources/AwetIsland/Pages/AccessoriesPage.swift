import AwetCore
import AwetUI
import SwiftUI

/// What is connected by Bluetooth, and what is left in it.
struct AccessoriesPage: View {
    let model: IslandModel
    private var accessories: AccessoryModel { model.models.accessories }

    var body: some View {
        Group {
            switch accessories.state {
            case .loading: PageNote(text: t("Lagi nyari aksesorinya..."))
            case .failed: PageNote(text: t("Aksesorinya nggak kebaca."), button: t("Coba lagi")) { accessories.refresh() }
            case .ready(let found) where found.isEmpty: EmptyObject(.keyboard, t("Nggak ada aksesori Bluetooth yang nyambung"))
            case .ready(let found): list(found)
            }
        }
        .frame(height: 174)
    }

    private func list(_ found: [Accessory]) -> some View {
        let lowest = found.compactMap(\.level).min()
        return HStack(alignment: .center, spacing: 20) {
            PageHero(value: lowest.map(Words.percent) ?? "\(found.count)", detail: lowest == nil ? t("aksesori") : t("paling dikit")) {
                IslandVessel(.batteryMedium, size: 74, level: lowest ?? 0, color: (lowest ?? 1) <= Quota.low ? Ink.float : Ink.water)
            }
            PageList(model: model, items: found, open: { _ in accessories.refresh() }) { row($0) }
            IconButton(icon: .refreshCw, tip: t("Baca lagi"), size: 38) { accessories.refresh() }
                .opacity(accessories.isReading ? 0.4 : 1)
        }
    }

    private func row(_ item: Accessory) -> some View {
        PageRow(
            title: item.name, detail: Self.parts(item), fact: item.level.map(Words.percent) ?? "–", tip: t("Baca lagi"),
            action: { accessories.refresh() }
        ) {
            Icon(icon(item.kind), size: 20).foregroundStyle((item.level ?? 1) <= Quota.low ? Ink.float : Ink.text)
        }
    }

    /// Left, right and case, when the earphones say more than one number.
    static func parts(_ item: Accessory) -> String? {
        let parts = [
            item.left.map { t("Kiri %@", Words.percent($0)) }, item.right.map { t("Kanan %@", Words.percent($0)) },
            item.box.map { t("Kotak %@", Words.percent($0)) },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func icon(_ kind: Accessory.Kind) -> IconName {
        switch kind {
        case .headphones: .headphones
        case .keyboard: .keyboard
        case .mouse: .mouse
        case .other: .plugZap
        }
    }
}
