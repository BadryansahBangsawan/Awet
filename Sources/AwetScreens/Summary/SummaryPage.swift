import AwetCore
import AwetUI
import SwiftUI

/// Ringkas: both tanks, live vitals, and up to three things to look at.
struct SummaryPage: View {
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.services) private var services: AppServices
    @Environment(\.isWindowVisible) private var isWindowVisible: Bool
    @Environment(Navigator.self) private var navigator: Navigator
    @AppStorage("summary.diskFirst") private var remembered = false
    /// From a request, such as a menu bar click or a snapshot. Not remembered.
    @State private var asked: Bool?
    @State private var vitalsToken: AnyObject?

    var body: some View {
        let items: [AttentionItem] = AttentionItem.top(services)
        let tile: CGFloat = (roomSize.width - 24) / 3
        VStack(spacing: Metrics.gap) {
            SummaryTanks(diskFirst: diskFirst, size: CGSize(width: roomSize.width, height: roomSize.height - 132))
            HStack(spacing: Metrics.gap) {
                ForEach(items) { item in
                    AttentionTile(item: item, width: tile)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(width: roomSize.width, alignment: .leading)
            .motion(Motion.card, value: items.map(\.id))
        }
        .roomHeader { VitalsPill(vitals: services.system.vitals, battery: services.battery.status?.reading) }
        .onAppear(perform: takeRequest)
        .onChange(of: isWindowVisible, initial: true) { vitalsToken = isWindowVisible ? services.system.startVitals() : nil }
        .onDisappear { vitalsToken = nil }
        .task { await refresh(returned: false) }
        .onLookAgain { await refresh(returned: $0) }
    }

    private func refresh(returned: Bool) async {
        await SummaryFreshness.of(services.system).refresh(services, returned: returned)
    }

    private var diskFirst: Binding<Bool> {
        Binding(get: { asked ?? remembered }, set: { asked = nil; remembered = $0 })
    }

    private func takeRequest() {
        guard navigator.request == "disk" || navigator.request == "battery" else { return }
        asked = navigator.request == "disk"
        navigator.request = nil
    }
}

struct VitalsPill: View {
    let vitals: SystemVitals?
    let battery: BatteryReading?

    var body: some View {
        InfoPill {
            if let vitals {
                Reading(.cpu, t("Prosesor"), "\(Fmt.number(vitals.cpu * 100))%")
                Reading(.memoryStick, t("Memori"), Self.memory(vitals), detail: t("Dipakai dari total, dalam GB"))
            }
            // One thermometer: two would look alike, and the battery's has its own page.
            if let celsius = vitals?.chip?.hottestC {
                Reading(.thermometer, t("Suhu chip"), Fmt.celsius(celsius))
            } else if let celsius = battery?.temperatureC ?? vitals?.temperatureC {
                Reading(.thermometer, t("Suhu baterai"), Fmt.celsius(celsius))
            }
            if let battery, battery.adapterConnected {
                Reading(.zap, t("Daya masuk"), Fmt.watts(battery.adapterInputWatts ?? 0))
            } else if let watts = vitals?.systemWatts {
                Reading(.zap, t("Daya dipakai"), Fmt.watts(watts))
            }
        }
    }

    static func memory(_ v: SystemVitals) -> String {
        let scale = MemoryScale(total: v.memoryTotalBytes)
        return Fmt.number(Double(v.memoryUsedBytes) / scale.gigabyte, digits: 1) + "/" + scale.total(v.memoryTotalBytes)
    }
}
