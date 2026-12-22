import AwetCore
import AwetUI
import SwiftUI

/// Baterai, Hemat daya: the float below which Low Power Mode comes on, and the watt cap.
struct SaverPage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        if let status = services.battery.status {
            SaverContent(battery: services.battery, status: status)
        } else {
            BatteryMissing()
        }
    }
}

private struct SaverContent: View {
    let battery: any BatteryService
    let status: BatteryStatus
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var showsCap = false
    @State private var isBusy = false

    /// What the switch turns on.
    private static let usual = 30

    var body: some View {
        let below: Int? = battery.lowPowerModeBelow
        let spare: CGFloat = max(0, roomSize.height - 524)
        VStack(spacing: Metrics.gap) {
            tank(below)
                .frame(height: 286 + spare)
            HStack(spacing: Metrics.gap) {
                saverTile(below)
                capTile
            }
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) { BatteryNotice(battery: battery) }
        .modalCard(isPresented: $showsCap, width: WattCapCard.width) {
            WattCapCard { showsCap = false }.services(services)
        }
        .onAppear(perform: takeRequest)
        .onChange(of: navigator.request) { takeRequest() }
    }

    private func tank(_ below: Int?) -> some View {
        let percent: Int = status.reading.percent
        let float: [TankFloat] = below.map { value in
            [
                TankFloat(
                    id: "saver", value: Double(value), range: 5...100, label: t("Hemat daya di bawah"), suffix: "%", icon: .leaf,
                    size: CGSize(width: 80, height: 30), fontSize: 14
                ) { await battery.setLowPowerMode(below: Int($0)) }
            ]
        } ?? []
        return Tank(
            level: status.reading.level, label: t("Baterai"),
            spoken: below.map { t("%@%%, hemat daya di bawah %@%%", "\(percent)", "\($0)") } ?? t("%@%%, hemat daya mati", "\(percent)"),
            number: TankNumber("\(percent)", size: 112), showsScale: true, floats: float, floatInset: 64)
    }

    private func set(_ below: Int?) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await battery.setLowPowerMode(below: below)
            isBusy = false
        }
    }

    private func saverTile(_ below: Int?) -> some View {
        ShelfTile(
            below.map { "\($0)%" } ?? t("Mati"), word: t("Hemat daya"), size: CGSize(width: 220, height: 200),
            objectSize: CGSize(width: 93, height: 93), cornerAt: .tube, hint: t("Low Power Mode nyala sendiri di bawah angka ini")
        ) {
            Vessel(.batteryMedium, size: 93, level: Double(below ?? 0), color: .water)
        } corner: {
            TubeSwitch(isOn: below != nil, label: t("Hemat daya otomatis")) { set($0 ? Self.usual : nil) }
        }
    }

    private var capTile: some View {
        let cap: Double? = battery.settings.maxBatteryWatts
        return ShelfTile(
            cap.map { Fmt.watts($0) } ?? t("Bebas"), word: t("Batas watt"), size: CGSize(width: 220, height: 200),
            objectSize: CGSize(width: 93, height: 93), hint: WattCapCard.explanation, action: { showsCap = true }
        ) {
            Vessel(.gauge, size: 93, level: cap.map { max(8, WattCapModel.fraction($0) * 100) } ?? 0)
        }
    }

    /// `wattcap` from elsewhere opens the card.
    private func takeRequest() {
        guard navigator.request == "wattcap" else { return }
        showsCap = true
        navigator.request = nil
    }
}
