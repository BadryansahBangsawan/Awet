import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds these pages: replace the placeholders, keep the ids.
@MainActor
enum BatteryMoreRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.battery, id: "schedule", title: t("Jadwal"), icon: .calendarClock, order: 1) {
            SchedulePage()
        }
        registry.add(.battery, id: "history", title: t("Riwayat"), icon: .chartArea, order: 2) {
            HistoryPage()
        }
        registry.add(.battery, id: "saver", title: t("Hemat daya"), icon: .leaf, order: 3) {
            SaverPage()
        }
        window(registry, "riwayat", page: "history") { DemoBattery() }
        window(registry, "riwayat-7", page: "history", request: "history.7") { DemoBattery() }
        window(registry, "riwayat-30", page: "history", request: "history.30") { DemoBattery() }
        window(registry, "riwayat-semua", page: "history", request: "history.0") { DemoBattery() }
        window(registry, "hemat", page: "saver") { onBattery() }
        window(registry, "hemat-cas", page: "saver") { DemoBattery() }
        saver(registry, "hemat-kosong") { DemoSaver(apps: []) }
        saver(registry, "hemat-banyak") {
            DemoSaver(apps: [
                SaverApp(bundleID: "test.long", name: "Aplikasi dengan nama yang panjang sekali sampai dua baris", isOn: true),
            ] + DemoSaver.design + [SaverApp(bundleID: "com.apple.Safari", name: "Safari", isRunning: true, cpu: 0.4)])
        }
        saver(registry, "hemat-pilih", request: "saver.add") { DemoSaver() }
        saver(registry, "hemat-app", request: "saver.app.com.spotify.client") { DemoSaver() }
        saver(registry, "hemat-app-pelan", request: "saver.app.com.hnc.Discord") { DemoSaver() }
        window(registry, "hemat-mati", page: "saver") {
            let battery = onBattery()
            battery.lowPowerModeBelow = nil
            return battery
        }
        window(registry, "batas-watt", page: "saver", request: "wattcap") { capped() }
        window(registry, "batas-watt-mati", page: "saver", request: "wattcap") { DemoBattery() }
        schedule(registry, "jadwal") { design() }
        schedule(registry, "jadwal-kosong") {
            let battery = design()
            battery.rules = []
            return battery
        }
        schedule(registry, "jadwal-banyak") {
            let battery = design()
            battery.rules += [
                ChargeRule(place: .pin, days: [6, 7], startMinute: 600, endMinute: 660, limit: 55, resume: 45),
                ChargeRule(place: .pin, days: [2], startMinute: 1200, endMinute: 1260, limit: 90, resume: 80, enabled: false),
            ]
            return battery
        }
        schedule(registry, "jadwal-izin") {
            let battery = design()
            battery.status?.phase = .helperMissing
            return battery
        }
        schedule(registry, "aturan-baru", request: "rule.new") { design() }
        let battery = design()
        schedule(registry, "aturan-ubah", request: "rule.\(battery.rules[0].id.uuidString)") { battery }
        schedule(registry, "aturan-tabrakan", request: "rule.new") {
            let battery = design()
            battery.rules.append(ChargeRule(place: .pin, days: [2], startMinute: 480, endMinute: 600, limit: 90, resume: 80))
            return battery
        }
    }

    private static func onBattery() -> DemoBattery { DemoBattery(watts: -19, phase: .batteryOnly) }

    private static func saver(
        _ registry: RoomRegistry, _ name: String, request: String? = nil, _ saver: @escaping @MainActor () -> DemoSaver
    ) {
        registry.snapshot(name) { [unowned registry] in
            let navigator = Navigator()
            navigator.open(.battery, page: "saver", request: request)
            return ShellView(
                services: Demo.services(battery: onBattery(), saver: saver()), registry: registry, navigator: navigator,
                isSnapshot: true, reduceMotion: true)
        }
    }

    private static func capped() -> DemoBattery {
        let battery = DemoBattery(watts: 20, phase: .pacing(watts: 20))
        var settings = battery.settings
        settings.maxBatteryWatts = 20
        // The demo takes settings at once; the card reads them back from the service.
        Task { await battery.apply(settings) }
        battery.status?.averageBatteryWatts = 19
        return battery
    }

    /// The rules of the approved design: office, home across midnight, and a trip on Tuesday.
    static func design() -> DemoBattery {
        let battery = DemoBattery()
        battery.rules = [
            ChargeRule(place: .work, days: Set(1...5), startMinute: 420, endMinute: 870, limit: 80, resume: 70),
            ChargeRule(place: .home, days: Set(1...7), startMinute: 990, endMinute: 420, limit: 60, resume: 50),
            ChargeRule(place: .travel, days: [2], startMinute: 870, endMinute: 990, limit: 100, resume: 90),
        ]
        return battery
    }

    private static func schedule(
        _ registry: RoomRegistry, _ name: String, request: String? = nil, _ battery: @escaping @MainActor () -> DemoBattery
    ) {
        window(registry, name, page: "schedule", request: request, battery)
    }

    static func window(
        _ registry: RoomRegistry, _ name: String, page: String, request: String? = nil,
        _ battery: @escaping @MainActor () -> DemoBattery
    ) {
        registry.snapshot(name) { [unowned registry] in
            let navigator = Navigator()
            navigator.open(.battery, page: page, request: request)
            return ShellView(services: Demo.services(battery: battery()), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
        }
    }
}
