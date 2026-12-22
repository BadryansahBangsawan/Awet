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

private struct VitalsPill: View {
    let vitals: SystemVitals?
    let battery: BatteryReading?

    var body: some View {
        InfoPill {
            if let vitals {
                Reading(.cpu, t("Prosesor"), "\(Fmt.number(vitals.cpu * 100))%")
                Reading(.memoryStick, t("Memori"), memory(vitals), detail: t("Dipakai dari total, dalam GB"))
            }
            if let celsius = battery?.temperatureC ?? vitals?.temperatureC {
                Reading(.thermometer, battery == nil ? t("Suhu") : t("Suhu baterai"), Fmt.celsius(celsius))
            }
            if let battery, battery.adapterConnected {
                Reading(.zap, t("Daya masuk"), Fmt.watts(battery.adapterInputWatts ?? 0))
            } else if let watts = vitals?.systemWatts {
                Reading(.zap, t("Daya dipakai"), Fmt.watts(watts))
            }
        }
    }

    private func memory(_ v: SystemVitals) -> String {
        Fmt.number(Double(v.memoryUsedBytes) / 1e9, digits: 1) + "/" + Fmt.number(Double(v.memoryTotalBytes) / 1e9)
    }
}
