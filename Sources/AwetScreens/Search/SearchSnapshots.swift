import AwetCore
import AwetUI
import SwiftUI

extension SearchRoom {
    static func registerSnapshots(in registry: RoomRegistry) {
        let long = AppInfo(
            url: URL(fileURLWithPath: "/Applications/Panjang.app"), bundleID: "contoh.panjang",
            name: "Spotlight Pro Studio Edition for Professional Creators 2026", version: "1", appBytes: 1, cacheBytes: 214_600_000_000)
        let scenes: [(String, String, @MainActor (DemoApps) -> Void)] = [
            ("cari", "spo", { _ in }),
            ("cari-kosong", "", { _ in }),
            ("cari-dua-baris", "s", { _ in }),
            ("cari-sampah", "cache", { _ in }),
            ("cari-setelan", "dark mode", { _ in }),
            ("cari-nihil", "qwerty", { _ in }),
            ("cari-panjang", "spotl", { $0.apps = .ready([long]) }),
            ("cari-belum-diukur", "spo", { demo in
                demo.apps = .ready((demo.apps.value ?? []).map { app in
                    var app = app
                    app.cacheBytes = nil
                    return app
                })
            }),
            ("cari-memuat", "spo", { $0.apps = .loading(progress: nil) }),
        ]
        for (name, query, prepare) in scenes {
            registry.snapshot(name) { stage(query, prepare) }
        }
        registry.snapshot("cari-lebar", size: CGSize(width: 1280, height: 900)) { stage("spo") { _ in } }
    }

    private static func stage(_ query: String, _ prepare: @MainActor (DemoApps) -> Void) -> some View {
        let apps = DemoApps()
        prepare(apps)
        let suite = "awet.demo.search"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        // A registry of its own: Ringkas behind a card that already has a query.
        let registry = RoomRegistry()
        SummaryRoom.register(in: registry)
        registry.setSearch { SearchCard(query: query, defaults: defaults) }
        let navigator = Navigator()
        navigator.open(.summary, request: "battery")
        navigator.isSearching = true
        return ShellView(services: Demo.services(apps: apps), registry: registry, navigator: navigator, isSnapshot: true)
    }
}
