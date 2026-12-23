import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum BatteryNowRoom {
    static func register(in registry: RoomRegistry) {
        registry.add(.battery, id: "now", title: t("Sekarang"), icon: .batteryCharging, order: 0) { BatteryNowPage() }
        snapshot(registry, "baterai") { DemoBattery() }
        registry.snapshot("baterai-lebar", room: .battery, page: "now", size: CGSize(width: 1280, height: 900))
        registry.snapshot("aliran-kecil", size: CGSize(width: 328, height: 72)) {
            DemoBattery().status.map { PowerFlow(face: BatteryFace($0), width: 328, compact: true) { _ in } }
        }
        registry.snapshot("baterai-batas-watt") { [unowned registry] in
            let battery = DemoBattery(watts: 38, phase: .charging(to: 80))
            battery.settings.maxBatteryWatts = 27
            battery.status?.averageBatteryWatts = 26
            let navigator = Navigator()
            navigator.open(.battery, page: "now", request: "wattcap")
            return ShellView(services: Demo.services(battery: battery), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
        }
        snapshot(registry, "baterai-penuh") { DemoBattery(phase: .charging(to: 100), mode: .chargeToFull).limited(to: 100) }
        snapshot(registry, "baterai-adaptor") { DemoBattery(watts: 0, phase: .adapterOnly, mode: .adapterOnly) }
        snapshot(registry, "baterai-pakai-baterai") { DemoBattery(watts: -19, phase: .batteryOnly, mode: .batteryOnly) }
        snapshot(registry, "baterai-nahan") { DemoBattery(level: 80, watts: 0, phase: .holding(at: 80)) }
        snapshot(registry, "baterai-layar-ditutup") {
            let battery = DemoBattery(level: 91, watts: 0, phase: .holding(at: 91))
            battery.status?.waitsForLid = true
            return battery
        }
        snapshot(registry, "baterai-panas") { DemoBattery(level: 71, watts: 0, phase: .heatPaused(temperatureC: 41), temperature: 41) }
        snapshot(registry, "baterai-pelan") {
            let battery = DemoBattery(watts: 38, phase: .charging(to: 80))
            battery.settings.maxBatteryWatts = 27
            battery.status?.averageBatteryWatts = 26
            return battery
        }
        snapshot(registry, "baterai-dicabut") { DemoBattery(level: 9, watts: -12, phase: .unplugged) }
        snapshot(registry, "baterai-gagal") { DemoBattery(level: 83, phase: .stillCharging) }
        snapshot(registry, "baterai-izin") { DemoBattery(level: 91, phase: .helperMissing) }
        snapshot(registry, "baterai-bentrok") { DemoBattery(level: 71, phase: .conflict(["AlDente"])) }
        snapshot(registry, "baterai-izin-lama") {
            let battery = DemoBattery()
            battery.helperUpdateAvailable = true
            return battery
        }
        snapshot(registry, "baterai-kosong") {
            let battery = DemoBattery()
            battery.status = nil
            return battery
        }
        snapshot(registry, "baterai-error") {
            let battery = DemoBattery()
            battery.lastError = "Batasnya belum kesimpan. Coba geser lagi."
            return battery
        }
    }

    private static func snapshot(_ registry: RoomRegistry, _ name: String, _ battery: @escaping @MainActor () -> DemoBattery) {
        registry.snapshot(name, room: .battery, page: "now") { Demo.services(battery: battery()) }
    }
}

extension DemoBattery {
    fileprivate func limited(to limit: Int) -> DemoBattery {
        status?.effectiveLimit = limit
        return self
    }
}
