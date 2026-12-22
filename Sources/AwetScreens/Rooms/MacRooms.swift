import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum MacRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.mac, id: "performance", title: t("Kinerja"), icon: .gauge, order: 0) { KinerjaPage() }
        registry.add(.mac, id: "ssd", title: t("SSD"), icon: .hardDrive, order: 1) { SSDPage() }
        registry.add(.mac, id: "protection", title: t("Pengaman"), icon: .shieldCheck, order: 2) { ProtectionPage() }
        registry.add(.mac, id: "apple", title: t("Fitur Apple"), icon: .sparkles, order: 3) { AppleFeaturesPage() }
        SSDSnapshots.register(in: registry)

        registry.snapshot("mac-kinerja", room: .mac, page: "performance")
        registry.snapshot("mac-kinerja-kosong", room: .mac, page: "performance") {
            let system = DemoSystem()
            system.vitals = SystemVitals(cpu: 1, memoryUsedBytes: 128 << 30, memoryTotalBytes: 128 << 30)
            system.topProcesses = []
            system.loginItems = []
            system.snapshotCount = 0
            var services = Demo.services()
            services.system = system
            return services
        }
        registry.snapshot("mac-kinerja-banyak", room: .mac, page: "performance") {
            let system = DemoSystem()
            system.loginItems += (1...6).map {
                LoginItem(id: "more\($0)", name: "App dengan nama yang panjang sekali \($0)", enabled: $0 % 2 == 0, canToggle: $0 % 3 != 0)
            }
            system.snapshotCount = 1234
            var services = Demo.services()
            services.system = system
            return services
        }
        registry.snapshot("mac-pengaman", room: .mac, page: "protection")
        registry.snapshot("mac-pengaman-belum", room: .mac, page: "protection") {
            let system = DemoSystem()
            system.protection = ProtectionCheck.Kind.allCases.map { ProtectionCheck(kind: $0, state: .unknown) }
            var services = Demo.services()
            services.system = system
            return services
        }
        registry.snapshot("mac-fitur", room: .mac, page: "apple")
        for (name, page) in [("mac-kinerja-besar", "performance"), ("mac-pengaman-besar", "protection"), ("mac-fitur-besar", "apple")] {
            registry.snapshot(name, size: CGSize(width: 1280, height: 900)) {
                let navigator = Navigator()
                navigator.open(.mac, page: page)
                return ShellView(services: Demo.services(), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
            }
        }
    }
}
