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
            HStack(spacing: 12) {
                ForEach(model.pages) { page in
                    Button { model.show(.page(page)) } label: {
                        ShelfItem(width: 84, label: page.title) {
                            if page == .cleaning { DropVessel(size: 56, level: level(page)) } else {
                                IslandVessel(kind(page), size: 56, level: level(page), color: color(page))
                            }
                        }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(page.title)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func kind(_ page: IslandPage) -> VesselKind {
        switch page {
        case .monitor: .gauge
        case .battery: .batteryMedium
        case .music: .music
        case .timer: .timer
        default: .bot
        }
    }

    /// Only what is known without starting a reader.
    private func level(_ page: IslandPage) -> Double {
        switch page {
        case .agent: model.facts.lowestQuota ?? 0
        case .monitor: model.services.system.vitals?.cpu ?? 0
        case .battery: (model.services.battery.status?.reading.level ?? 0) / 100
        case .cleaning: JunkTotal(model.services.cleanup).bytes > 0 ? 0.5 : 0
        case .timer: model.timer.isRunning ? model.timer.left(at: model.now()) / max(1, model.timer.length) : 0
        default: 0.6
        }
    }

    private func color(_ page: IslandPage) -> Color {
        switch page {
        case .agent: (model.facts.lowestQuota ?? 1) <= Quota.low ? Ink.float : Ink.water
        default: Ink.water
        }
    }
}
