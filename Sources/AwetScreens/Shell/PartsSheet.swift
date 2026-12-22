import AwetCore
import AwetUI
import SwiftUI

/// Every part on one sheet: `Awet --snapshot parts out.png`. Open it before building a screen.
struct PartsSheet: View {
    @State private var tab = "a"
    @State private var day = 2
    @State private var query = ""
    @State private var isOn = true
    @State private var limit = 80.0
    @State private var resume = 70.0

    var body: some View {
        AwetRoot {
            VStack(alignment: .leading, spacing: 18) {
                controls
                HStack(spacing: 12) { tanks }
                HStack(spacing: 12) { tiles }
                InfoStrip {
                    Reading(.thermometer, t("Suhu"), "31 °C")
                    Reading(.heartPulse, t("Kesehatan"), "94%")
                    Reading(.repeat, t("Siklus"), "212")
                }
                objects
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.canvas)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            IconTabs([TabItem("a", t("Sekarang"), .batteryCharging), TabItem("b", t("Jadwal"), .calendarClock)], selection: $tab)
            ChoiceBar([.init(1, "Sen"), .init(2, "Sel"), .init(3, "Rab")], selection: $day)
            PillButton(t("Kuras"), icon: .brushCleaning) {}
            PillButton(t("Batal"), look: .inset, height: 38) {}
            RoundButton(.search, label: t("Cari")) {}
            TubeSwitch(isOn: isOn, label: t("Suara")) { isOn = $0 }
            Tick(isOn: isOn, label: t("Pilih")) { isOn = $0 }
            Tick(isOn: !isOn, label: t("Pilih")) { isOn = !$0 }
            Spinner()
            SearchField(text: $query, label: t("Cari"))
        }
    }

    @ViewBuilder private var tanks: some View {
        Tank(
            level: 64, label: t("Baterai"), number: TankNumber("64", size: 84), status: [TankStatus(.zap, "80%"), TankStatus(.clock, "14.20")],
            flows: true, showsScale: true,
            floats: [
                TankFloat(id: "limit", value: limit, range: 50...100, label: t("Batas ngecas")) { limit = $0 },
                TankFloat(id: "resume", value: resume, range: 20...98, label: t("Mulai lagi"), size: CGSize(width: 32, height: 16)) { resume = $0 },
            ])
            .frame(width: 420, height: 220)
        Tank(
            level: 70, label: t("Disk"), number: TankNumber("8,7", unit: "GB", size: 54, unitSize: 18, place: .fixed(200)),
            layers: [TankLayer(id: "a", percent: 25, color: .sand1), TankLayer(id: "b", percent: 15, color: .sand2)])
            .frame(width: 232, height: 220)
        StateMessage(.sparkles, level: 88, title: t("Udah bersih")).frame(height: 220)
    }

    @ViewBuilder private var tiles: some View {
        ShelfTile("31,4 GB", word: "Cache", size: CGSize(width: 138, height: 166), objectSize: CGSize(width: 93, height: 93), action: {}) {
            Vessel(.fileStack, size: 93, level: 86, color: .sand1)
        } corner: {
            TickMark(isOn: true)
        }
        ShelfTile("Zoom", word: "6.5  →  6.6", size: CGSize(width: 138, height: 166), objectSize: CGSize(width: 93, height: 93)) {
            Jar(bundleID: "us.zoom.xos", size: 93)
        }
        ShelfTile("Firewall", size: CGSize(width: 138, height: 166), objectSize: CGSize(width: 69, height: 69), cornerAt: .tube) {
            Vessel(.shieldAlert, size: 69, level: 20, color: .float)
        } corner: {
            TubeSwitch(isOn: false, label: "Firewall") { _ in }
        }
        HeroTile(t("Kuras"), icon: .brushCleaning, size: CGSize(width: 138, height: 166)) {}
        Bubble(.film, color: .water, radius: 76, value: "62 GB", name: "Video") {}
        TipCard(title: "Kesehatan 94%", detail: "Baterai masih bisa nampung 94% dari waktu baru")
    }

    private var objects: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 6), count: 20), alignment: .leading, spacing: 8) {
            ForEach(VesselKind.allCases, id: \.self) { kind in Vessel(kind, size: 40, level: 55) }
        }
    }
}
