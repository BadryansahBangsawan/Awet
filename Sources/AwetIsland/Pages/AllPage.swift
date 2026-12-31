import AwetCore
import AwetUI
import SwiftUI

/// Every page that is built and switched on, as an object that shows its own level.
struct AllPage: View {
    let model: IslandModel

    var body: some View {
        if model.pages.isEmpty {
            PageNote(text: t("Semua halaman lagi dimatiin."), button: t("Pilih halaman")) { model.leave(for: "settings") }
                .frame(height: 106)
        } else {
            VStack(spacing: 14) {
                ForEach(0..<Self.rows(pages.count), id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(pages.dropFirst(row * perRow).prefix(perRow)) { item($0, width: perRow > 6 ? 72 : 84) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear {
                let model = model, pages = pages
                model.keys.select(count: pages.count) { model.show(.page(pages[$0])) }
            }
        }
    }

    private var pages: [IslandPage] { model.pages }
    /// One row up to seven, as in the design; two even rows above that.
    static func rows(_ count: Int) -> Int { count > 7 ? (count > 14 ? 3 : 2) : 1 }
    private var perRow: Int { max(1, Int((Double(pages.count) / Double(Self.rows(pages.count))).rounded(.up))) }

    private func item(_ page: IslandPage, width: CGFloat) -> some View {
        let chosen = model.keys.index.map { pages.indices.contains($0) && pages[$0] == page } ?? false
        return ReachingButton(x: 3, y: 7) { model.show(.page(page)) } label: {
            ShelfItem(width: width, label: page.title) {
                if page == .cleaning { DropVessel(size: 56, level: level(page) ?? 0) } else {
                    IslandVessel(kind(page), size: 56, level: level(page), color: color(page))
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(chosen ? Ink.tank : .clear))
        }
        .accessibilityLabel(page.title)
    }

    private func kind(_ page: IslandPage) -> VesselKind {
        switch page {
        case .monitor: .gauge
        case .battery: .batteryMedium
        case .music: .music
        case .timer: .timer
        case .notifications: .bell
        case .calendar: .calendarDays
        case .downloads: .arrowDownToLine
        case .sound: .volume2
        case .controls: .slidersHorizontal
        case .clipboard: .clipboard
        case .notes: .notebookPen
        case .camera: .camera
        case .capture: .scan
        case .files: .folder
        case .tools: .wrench
        case .watch: .eye
        case .setups: .appWindow
        case .accessories: .keyboard
        case .cooler: .thermometer
        case .agent, .cleaning: .bot
        }
    }

    /// Only what is known without starting a reader. nil draws the object solid.
    private func level(_ page: IslandPage) -> Double? {
        switch page {
        case .agent: model.facts.lowestQuota ?? 0
        case .monitor: model.services.system.vitals?.cpu ?? 0
        case .battery: (model.services.battery.status?.reading.level ?? 0) / 100
        case .cleaning: JunkTotal(model.services.cleanup).bytes > 0 ? 0.5 : 0
        case .timer: model.timer.isRunning ? model.timer.left(at: model.now()) / max(1, model.timer.length) : 0
        case .notifications: model.log.today(model.now()).isEmpty ? 0 : 0.6
        case .music: 0.6
        case .calendar: AgendaModel.dayLeft(at: model.now())
        default: nil
        }
    }

    private func color(_ page: IslandPage) -> Color {
        switch page {
        case .agent: (model.facts.lowestQuota ?? 1) <= Quota.low ? Ink.float : Ink.water
        default: Ink.water
        }
    }
}
