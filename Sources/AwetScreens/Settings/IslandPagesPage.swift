import AwetCore
import AwetUI
import SwiftUI

/// Halaman island: a switch for each page the island can draw.
struct IslandPagesPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(Navigator.self) private var navigator: Navigator

    /// The order of the design.
    static func shown(_ available: Set<IslandPage>, coolerKnown: Bool) -> [IslandPage] {
        IslandPage.offered(coolerKnown: coolerKnown).filter(available.contains)
    }

    static func look(_ page: IslandPage) -> (name: String, kind: VesselKind) {
        switch page {
        case .agent: (t("Agent"), .bot)
        case .monitor: (t("Monitor Mac"), .gauge)
        case .battery: (t("Baterai"), .batteryMedium)
        case .cleaning: (t("Bersihkan"), .eraser)
        case .music: (t("Musik"), .music)
        case .notifications: (t("Notifikasi"), .bell)
        case .calendar: (t("Kalender"), .calendarDays)
        case .timer: (t("Timer"), .timer)
        case .downloads: (t("Unduhan"), .arrowDownToLine)
        case .sound: (t("Suara"), .volume2)
        case .clipboard: (t("Papan klip"), .clipboard)
        case .notes: (t("Catatan"), .notebookPen)
        case .camera: (t("Kamera"), .camera)
        case .capture: (t("Tangkapan"), .scan)
        case .files: (t("File"), .folder)
        case .controls: (t("Kontrol"), .slidersHorizontal)
        case .tools: (t("Alat"), .wrench)
        case .watch: (t("Pantau"), .eye)
        case .setups: (t("Setup"), .appWindow)
        case .accessories: (t("Aksesori"), .keyboard)
        case .cooler: (t("Pendingin"), .thermometer)
        }
    }

    var body: some View {
        let pages = Self.shown(IslandPage.available, coolerKnown: services.cooler.isKnown)
        let columns = Array(repeating: GridItem(.fixed(104), spacing: 12), count: min(7, max(1, pages.count)))
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(pages) { page in tile(page) }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader {
            HStack(spacing: 12) {
                BackHeader(title: t("Halaman island"))
                PillButton(t("Cara tampil"), icon: .slidersHorizontal, look: .card, height: 36) { navigator.open(.settings, page: "behaviour") }
            }
        }
    }

    private func tile(_ page: IslandPage) -> some View {
        let look = Self.look(page)
        let on = services.preferences.islandPages.contains(page)
        let toggle = { (next: Bool) in
            if next { services.preferences.islandPages.insert(page) } else { services.preferences.islandPages.remove(page) }
        }
        return ShelfTile(
            look.name, size: CGSize(width: 104, height: 166), objectSize: CGSize(width: 56, height: 56), cornerAt: .tube,
            label: look.name, hint: on ? t("Muncul di island") : t("Nggak dimuat")
        ) {
            Vessel(look.kind, size: 56, level: on ? 84 : 0)
                .contentShape(Rectangle())
                .onTapGesture { toggle(!on) }
        } corner: {
            TubeSwitch(isOn: on, label: t("Halaman %@", look.name), onChange: toggle)
        }
    }
}
