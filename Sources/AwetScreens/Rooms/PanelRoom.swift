import AwetCore
import AwetUI
import SwiftUI

/// The menu bar panel in its states, as snapshots. The app hosts `PanelView` in the menu bar.
@MainActor
enum PanelRoom {
    static func register(in registry: RoomRegistry) {
        add(registry, "panel") { DemoBattery() }
        add(registry, "panel-nahan") { DemoBattery(level: 80, watts: 0, phase: .holding(at: 80)) }
        add(registry, "panel-penuh") { DemoBattery(level: 86, watts: 34, phase: .charging(to: 100), mode: .chargeToFull).limited(100) }
        add(registry, "panel-adaptor") { DemoBattery(watts: 0, phase: .adapterOnly, mode: .adapterOnly) }
        add(registry, "panel-baterai") { DemoBattery(level: 76, watts: -19, phase: .batteryOnly, mode: .batteryOnly) }
        add(registry, "panel-panas") { DemoBattery(level: 71, watts: 0, phase: .heatPaused(temperatureC: 41), temperature: 41) }
        add(registry, "panel-kalibrasi") { DemoBattery(level: 91, watts: 33, phase: .calibrating) }
        add(registry, "panel-gagal") { DemoBattery(level: 83, phase: .stillCharging) }
        add(registry, "panel-izin") { DemoBattery(level: 91, phase: .helperMissing) }
        add(registry, "panel-bentrok") { DemoBattery(level: 71, phase: .conflict(["AlDente"])) }
        add(registry, "panel-belum-kebaca") { DemoBattery(watts: 0, phase: .unreadable) }
        add(registry, "panel-layar-ditutup") {
            let battery = DemoBattery(level: 91, watts: 0, phase: .holding(at: 91))
            battery.status?.waitsForLid = true
            return battery
        }
        add(registry, "panel-izin-lama") {
            let battery = DemoBattery()
            battery.helperUpdateAvailable = true
            return battery
        }
        disk(registry, "panel-belum-dicek", hasAccess: true)
        disk(registry, "panel-perlu-izin", hasAccess: false)
        add(registry, "panel-kosong") {
            let battery = DemoBattery()
            battery.status = nil
            return battery
        }
    }

    private static func disk(_ registry: RoomRegistry, _ name: String, hasAccess: Bool) {
        registry.snapshot(name, size: CGSize(width: PanelView.width, height: 410)) {
            let cleanup = DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0) })
            cleanup.lastScan = nil
            cleanup.hasDiskAccess = hasAccess
            return AwetRoot(reduceMotion: true) { PanelView() }.services(Demo.services(cleanup: cleanup))
        }
    }

    private static func add(_ registry: RoomRegistry, _ name: String, _ battery: @escaping @MainActor () -> DemoBattery) {
        let height: CGFloat = name == "panel-kosong" ? 256 : 410
        registry.snapshot(name, size: CGSize(width: PanelView.width, height: height)) {
            AwetRoot(reduceMotion: true) { PanelView() }.services(Demo.services(battery: battery()))
        }
    }
}

extension DemoBattery {
    fileprivate func limited(_ limit: Int) -> DemoBattery {
        status?.effectiveLimit = limit
        return self
    }
}
