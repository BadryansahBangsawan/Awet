import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum SummaryRoom {
    static func register(in registry: RoomRegistry) {
        registry.add(.summary) { SummaryPage() }
        registry.snapshot("ringkas-baterai", room: .summary, request: "battery")
        registry.snapshot("ringkas-keran", room: .summary, request: "battery") {
            Demo.services(battery: DemoBattery(level: 46, watts: 0, phase: .adapterOnly, mode: .adapterOnly))
        }
        registry.snapshot("ringkas-disk", room: .summary, request: "disk")
        registry.snapshot("ringkas-lebar", room: .summary, request: "battery", size: CGSize(width: 1280, height: 900))
        registry.snapshot("ringkas-tanpa-baterai", room: .summary, request: "disk") {
            let battery = DemoBattery()
            battery.status = nil
            return Demo.services(battery: battery)
        }
        registry.snapshot("ringkas-belum-dicek", room: .summary, request: "disk") {
            let cleanup = DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0) })
            cleanup.lastScan = nil
            return Demo.services(cleanup: cleanup)
        }
        registry.snapshot("ringkas-perlu-izin", room: .summary, request: "disk") {
            let cleanup = DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0, state: .needsDiskAccess) })
            cleanup.lastScan = nil
            cleanup.hasDiskAccess = false
            return Demo.services(cleanup: cleanup)
        }
        registry.snapshot("ringkas-bersih", room: .summary, request: "disk") {
            Demo.services(cleanup: DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0, state: .ready) }))
        }
    }
}
