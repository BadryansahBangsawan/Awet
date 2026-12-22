import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// Baterai, Hemat daya: the float below which Low Power Mode comes on, the watt cap, and the apps to slow down.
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
    @State private var showsPicker = false
    @State private var shownApp: String?
    @Environment(\.isWindowVisible) private var isWindowVisible: Bool
    @State private var isBusy = false

    /// What the switch turns on.
    private static let usual = 30

    var body: some View {
        let below: Int? = battery.lowPowerModeBelow
        let spare: CGFloat = max(0, roomSize.height - 524)
        VStack(spacing: Metrics.gap) {
            tank(below)
                .frame(height: 286 + spare)
                .overlay(alignment: .topLeading) { controls(below) }
            SaverShelf(
                saver: services.saver, isCharging: isCharging, width: roomSize.width,
                open: { shownApp = $0.bundleID }, add: { showsPicker = true })
        }
        .overlay(alignment: .bottom) { BatteryNotice(battery: battery) }
        .modalCard(isPresented: $showsCap, width: WattCapCard.width) {
            WattCapCard { showsCap = false }.services(services)
        }
        .modalCard(isPresented: $showsPicker, width: SaverPickerCard.width) {
            SaverPickerCard { showsPicker = false }.services(services)
        }
        .modalCard(
            isPresented: Binding(get: { shownApp != nil }, set: { if !$0 { shownApp = nil } }), width: SaverAppCard.width
        ) {
            SaverAppCard(bundleID: shownApp ?? "", isCharging: isCharging) { shownApp = nil }.services(services)
        }
        .task(id: Watched(isVisible: isWindowVisible, apps: services.saver.apps.map(\.id))) {
            if isWindowVisible { await services.saver.refresh() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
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

    private struct Watched: Equatable {
        var isVisible: Bool
        var apps: [String]
    }

    /// Running on the battery alone, which is when the listed apps are slowed.
    private var isCharging: Bool { status.reading.adapterConnected && status.phase != .batteryOnly }

    private func refresh() {
        guard isWindowVisible else { return }
        Task { await services.saver.refresh() }
    }

    private func set(_ below: Int?) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await battery.setLowPowerMode(below: below)
            isBusy = false
        }
    }

    /// The automatic Low Power Mode and the watt cap, on the tank they both act on.
    private func controls(_ below: Int?) -> some View {
        let cap: Double? = battery.settings.maxBatteryWatts
        return VStack(alignment: .leading, spacing: 8) {
            PillButton(
                below == nil ? t("Hemat daya mati") : t("Hemat daya nyala"), icon: .leaf, look: .onWater, height: 32, isBusy: isBusy
            ) { set(below == nil ? Self.usual : nil) }
                .tip(t("Hemat daya otomatis"), t("Low Power Mode nyala sendiri di bawah angka ini"))
            PillButton(t("Batas watt: %@", cap.map { Fmt.watts($0) } ?? t("Bebas")), icon: .gauge, look: .onWater, height: 32) {
                showsCap = true
            }
            .tip(t("Batas watt"), WattCapCard.explanation)
        }
        .padding(14)
    }

    /// `wattcap` from elsewhere opens the card.
    private func takeRequest() {
        guard let request = navigator.request else { return }
        if request == "wattcap" {
            showsCap = true
        } else if request == "saver.add" {
            showsPicker = true
        } else if request.hasPrefix("saver.app.") {
            shownApp = String(request.dropFirst("saver.app.".count))
        } else {
            return
        }
        navigator.request = nil
    }
}
