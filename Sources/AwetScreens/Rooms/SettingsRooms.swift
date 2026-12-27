import AwetCore
import AwetUI
import SwiftUI

/// Setelan and its inner pages. Open one with `navigator.open(.settings, page: "mascot")`.
@MainActor
enum SettingsRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.settings) { SettingsHome().followsSettingsRequests() }
        add(registry, "mascot", 1) { MascotPage() }
        add(registry, "island", 2) { IslandPagesPage() }
        add(registry, "excluded", 3) { ExclusionsPage() }
        add(registry, "history", 4) { CleanHistoryPage() }
        add(registry, "language", 5) { LanguagePage() }
        add(registry, "schedule", 6) { CleanSchedulePage() }
        add(registry, "battery", 7) { BatteryPermissionPage() }
        add(registry, "update", 8) { UpdatePage() }
        add(registry, "licenses", 9) { LicensesPage() }
        add(registry, "uninstall", 10) { RemoveAwetPage() }
        add(registry, "permissions", 11) { PermissionsPage() }
        add(registry, "behaviour", 12) { IslandBehaviourPage() }

        for (name, page) in [
            ("setelan", "main"), ("maskot", "mascot"), ("halaman-island", "island"), ("dilewati", "excluded"),
            ("riwayat-kuras", "history"), ("bahasa", "language"), ("jadwal-kuras", "schedule"), ("izin-baterai", "battery"),
            ("versi", "update"), ("lisensi", "licenses"), ("copot", "uninstall"),
            ("cara-island", "behaviour"),
        ] {
            registry.snapshot(name, room: .settings, page: page)
        }
        PermissionScenes.register(in: registry)
        for (name, page) in [("setelan-besar", "main"), ("maskot-besar", "mascot"), ("halaman-island-besar", "island")] {
            registry.snapshot(name, size: CGSize(width: 1280, height: 900)) {
                let navigator = Navigator()
                navigator.open(.settings, page: page)
                return ShellView(services: Demo.services(), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
            }
        }
        registry.snapshot("maskot-ukuran", size: CGSize(width: 684, height: 524)) {
            MascotPage(showsRealSize: true).services(Demo.services()).environment(Navigator())
        }
        registry.snapshot("dilewati-kosong", room: .settings, page: "excluded") {
            let cleanup = DemoCleanup()
            cleanup.excludedPaths = []
            return Demo.services(cleanup: cleanup)
        }
        registry.snapshot("dilewati-banyak", room: .settings, page: "excluded") {
            let cleanup = DemoCleanup()
            cleanup.excludedPaths = (1...30).map { "~/Projects/folder-dengan-nama-yang-sangat-panjang-sekali-\($0)/build/cache/penting/sekali/\($0)" }
            return Demo.services(cleanup: cleanup)
        }
        registry.snapshot("riwayat-kuras-kosong", room: .settings, page: "history") {
            let cleanup = DemoCleanup()
            cleanup.history = []
            return Demo.services(cleanup: cleanup)
        }
        registry.snapshot("izin-baterai-belum", room: .settings, page: "battery") {
            Demo.services(battery: DemoBattery(phase: .helperMissing))
        }
        registry.snapshot("izin-baterai-lama", room: .settings, page: "battery") {
            let battery = DemoBattery()
            battery.helperUpdateAvailable = true
            return Demo.services(battery: battery)
        }
        registry.snapshot("versi-tanpa-update", room: .settings, page: "update") {
            let updater = DemoUpdater()
            updater.canCheck = false
            var services = Demo.services()
            services.updater = updater
            return services
        }
        registry.snapshot("setelan-sorot") {
            let navigator = Navigator()
            navigator.open(.settings, page: "main", request: "settings.sounds")
            return ShellView(services: Demo.services(), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
        }
    }

    private static func add<Content: View>(
        _ registry: RoomRegistry, _ id: String, _ order: Int, @ViewBuilder page: @escaping @MainActor () -> Content
    ) {
        registry.add(.settings, id: id, order: order) { page().followsSettingsRequests() }
    }
}
