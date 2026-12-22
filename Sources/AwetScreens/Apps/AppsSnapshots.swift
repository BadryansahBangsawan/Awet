import AwetCore
import AwetUI
import SwiftUI

/// Every screen and state of the room, for `Awet --snapshot`.
@MainActor
enum AppsSnapshots {
    static func register(in registry: RoomRegistry) {
        func add(_ name: String, page: String = "installed", services: @escaping @MainActor () -> AppServices) {
            registry.snapshot(name, room: .apps, page: page, services: services)
        }
        add("aplikasi") { installed() }
        large("aplikasi-besar", page: "installed", in: registry) { installed(apps: .ready(extremes)) }
        large("hapus-besar", page: "installed", in: registry) { uninstalling() }
        large("update-besar", page: "updates", in: registry) { Demo.services(apps: updatesApps()) }
        large("sisa-besar", page: "leftovers", in: registry) { Demo.services() }
        add("aplikasi-kosong") { installed(apps: .ready([])) }
        add("aplikasi-memuat") { installed(apps: .loading(progress: nil)) }
        add("aplikasi-gagal") { installed(apps: .failed(t("Folder Aplikasi nggak bisa dibaca."))) }
        add("aplikasi-cari-kosong") { installed { $0.query = "photoshop" } }
        add("aplikasi-panjang") { installed(apps: .ready(extremes)) { $0.selectedID = extremes.first?.id } }
        add("aplikasi-bawaan") {
            installed(apps: .ready([protected] + demoApps)) { $0.selectedID = protected.id }
        }
        add("hapus") { uninstalling() }
        add("hapus-jalan") { uninstalling(running: true) }
        // The demo removal takes longer than the capture, so this shows it half way.
        add("hapus-dicabut") { uninstalling { _, open in Task { await open.remove() } } }
        add("hapus-lepas-centang") { uninstalling { _, open in
            if let tile = open.tiles[1].first { open.toggle(tile) }
        } }
        add("hapus-selesai") { settled(remaining: []) }
        add("hapus-sisa") { settled(remaining: ["background", "permissions"]) }
        add("hapus-sisa-ekstensi") { settled(remaining: [], extensionLeft: true) }
        add("hapus-gagal") { settled(remaining: nil) }
        add("hapus-bawaan") { uninstalling(app: protected) }
        add("hapus-tanpa-akses") {
            let services = uninstalling()
            let cleanup = DemoCleanup()
            cleanup.hasDiskAccess = false
            return Demo.services(cleanup: cleanup, apps: services.apps as? DemoApps)
        }
        add("update", page: "updates") { Demo.services(apps: updatesApps()) }
        add("update-jalan", page: "updates") {
            Demo.services(apps: updatesApps([.downloading(0.46), .installing, .failed(t("Unduhannya putus di tengah"))]))
        }
        add("update-terbaru", page: "updates") {
            let apps = updatesApps()
            apps.updates = .ready([])
            return Demo.services(apps: apps)
        }
        add("update-gagal-cek", page: "updates") {
            let apps = DemoApps()
            apps.updates = .failed(t("Nggak ada internet, jadi belum bisa cek."))
            return Demo.services(apps: apps)
        }
        add("sisa", page: "leftovers") { Demo.services() }
        add("sisa-banyak", page: "leftovers") {
            let apps = DemoApps()
            let paths = [URL(fileURLWithPath: "/Users/demo/a"), URL(fileURLWithPath: "/Users/demo/b")]
            apps.orphans = .ready((1...11).map { n in
                OrphanGroup(
                    id: "\(n)", name: n == 1 ? "com.contoh.aplikasi.dengan.nama.yang.panjang.sekali" : "Sisa \(n)",
                    leftovers: [Leftover(
                        id: "\(n)", kind: .cache, layer: .deep, paths: paths, bytes: Int64(n) * 310_000_000,
                        ownership: .proven("demo"))], suggested: n % 3 != 0)
            })
            return Demo.services(apps: apps)
        }
        add("sisa-kosong", page: "leftovers") {
            let apps = DemoApps()
            apps.orphans = .ready([])
            return Demo.services(apps: apps)
        }
        add("sisa-memuat", page: "leftovers") {
            let apps = DemoApps()
            apps.orphans = .loading(progress: nil)
            return Demo.services(apps: apps)
        }
    }

    /// The window at 1400 x 900.
    private static func large(
        _ name: String, page: String, in registry: RoomRegistry, services: @escaping @MainActor () -> AppServices
    ) {
        registry.snapshot(name, size: CGSize(width: 1400, height: 900)) { [unowned registry] in
            let navigator = Navigator()
            navigator.open(.apps, page: page)
            return ShellView(services: services(), registry: registry, navigator: navigator, isSnapshot: true)
        }
    }

    static var demoApps: [AppInfo] { DemoApps().apps.value ?? [] }

    static let protected = AppInfo(
        url: URL(fileURLWithPath: "/System/Applications/Music.app"), bundleID: "com.apple.Music", name: "Musik",
        version: "1.0", appBytes: 210_000_000, cacheBytes: 40_000_000, dataBytes: 12_000_000, isProtected: true)

    static var extremes: [AppInfo] {
        let long = AppInfo(
            url: URL(fileURLWithPath: "/Applications/Panjang.app"), bundleID: "test.long",
            name: "Aplikasi Dengan Nama Yang Panjang Banget Sampai Nggak Muat Di Mana Pun", version: "1.0",
            appBytes: 1_250_000_000_000, cacheBytes: 310_000_000_000, dataBytes: 90_000_000_000)
        let none = AppInfo(
            url: URL(fileURLWithPath: "/Applications/Nol.app"), bundleID: "test.zero", name: "Nol", version: "1.0",
            appBytes: 0, cacheBytes: 0, dataBytes: 0)
        let unknown = AppInfo(
            url: URL(fileURLWithPath: "/Applications/Belum.app"), bundleID: "test.unknown", name: "Belum diukur", version: "1.0")
        return [long, none, unknown] + demoApps + (1...14).map {
            AppInfo(
                url: URL(fileURLWithPath: "/Applications/App \($0).app"), bundleID: "test.\($0)", name: "App \($0)",
                version: "1.0", appBytes: Int64($0) * 30_000_000)
        }
    }

    /// The plan of the design: nine findings, two of them left alone.
    static func plan(for app: AppInfo) -> UninstallPlan {
        func item(
            _ kind: LeftoverKind, _ layer: RootLayer, _ bytes: Int64, count: Int = 1,
            _ ownership: Leftover.Ownership = .proven("bundle id"), paths: [String] = []
        ) -> Leftover {
            let home = "/Users/demo/Library"
            let urls = (paths.isEmpty ? ["\(home)/\(kind.rawValue)"] : paths).map { URL(fileURLWithPath: $0) }
            return Leftover(
                id: kind.rawValue, kind: kind, layer: layer, paths: urls, bytes: bytes, count: count, ownership: ownership)
        }
        return UninstallPlan(app: app, leftovers: [
            item(.app, .surface, 443_000_000, paths: [app.url.path]),
            item(.cache, .surface, 1_320_000_000),
            item(.userFiles, .surface, 2_100_000_000, .usersOwn, paths: ["/Users/demo/Music/Spotify"]),
            item(.login, .deep, 77_000_000),
            item(.settings, .deep, 0, count: 4),
            item(.shared, .deep, 12_000_000, .sharedWith(["Discord"])),
            item(.background, .root, 0), item(.permissions, .root, 0, count: 2), item(.receipt, .root, 0),
        ])
    }

    private static var spotify: AppInfo {
        demoApps.first { $0.name == "Spotify" } ?? protected
    }

    private static func installed(
        apps: Loadable<[AppInfo]>? = nil, configure: (AppsModel) -> Void = { _ in }
    ) -> AppServices {
        let service = DemoApps()
        if let apps { service.apps = apps }
        let services = Demo.services(apps: service)
        let model = AppsModel.of(service)
        model.now = { Demo.now }
        model.isRunning = { _ in false }
        model.selectedID = spotify.id
        configure(model)
        return services
    }

    private static func uninstalling(
        app: AppInfo? = nil, running: Bool = false, configure: (AppsModel, UninstallModel) -> Void = { _, _ in }
    ) -> AppServices {
        let services = installed()
        let model = AppsModel.of(services.apps)
        model.isRunning = { _ in running }
        model.openUninstall(app ?? spotify)
        if let open = model.uninstall {
            open.apply(plan(for: open.app))
            open.hasGrown = true
            configure(model, open)
        }
        return services
    }

    /// `remaining` nil means nothing could be removed.
    private static func settled(remaining: [String]?, extensionLeft: Bool = false) -> AppServices {
        let services = uninstalling()
        guard let open = AppsModel.of(services.apps).uninstall, let plan = open.plan else { return services }
        let ticked = plan.leftovers.filter { open.ticked.contains($0.id) }
        var left = ticked.filter { remaining?.contains($0.id) ?? true }
        let failures = left.flatMap(\.paths).map {
            CleanResult.Failure(path: $0.path, reason: t("macOS nolak, butuh izin admin"))
        }
        let removed = ticked.filter { !left.contains($0) }
        if extensionLeft {
            left.append(Leftover(id: "extension", kind: .systemExtension, layer: .root, paths: [], bytes: 0, ownership: .unclear))
        }
        open.settle(UninstallResult(
            removed: removed, remaining: left, failures: failures))
        return services
    }

    private static func updatesApps(_ states: [AppUpdate.State] = []) -> DemoApps {
        let apps = DemoApps()
        var updates = apps.updates.value ?? []
        for (i, old) in [("6.5", "6.6"), ("0.0.361", "0.0.364"), ("12.1", "12.2")].enumerated() where i < updates.count {
            updates[i].app.version = old.0
            updates[i].newVersion = old.1
            if i < states.count { updates[i].state = states[i] }
        }
        updates[0].app.name = "Zoom"
        apps.updates = .ready(updates)
        return apps
    }
}
