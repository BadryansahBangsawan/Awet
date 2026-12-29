import AwetCore
import AwetUI
import SwiftUI

/// One thing search can open, and how it looks on the shelf.
struct SearchTarget: Identifiable, Equatable {
    enum Look: Equatable {
        case app(AppInfo)
        case vessel(VesselKind, level: Double, color: Color)
        case solid(VesselKind)
    }
    var id: String
    var title: String
    var word = ""
    var look: Look
    var room: Room
    var page: String?
    /// Passed to `Navigator.request`; the page decides what to show with it.
    var request: String?
    /// Opens the uninstall page of this app. Nothing is deleted from here.
    var uninstall: URL?
    var aliases: [String] = []
    /// What the index matches, when it is not the title.
    var name: String?
    var hint = ""
}

/// Everything search knows, except which words were typed.
enum SearchCatalog {
    /// Rooms and pages first: they are few, and someone who types "cache" wants the room before an app.
    static func targets(apps: [AppInfo], groups: [JunkGroup], setups: [WorkSetup] = []) -> [SearchTarget] {
        pages + setups.map(setup) + JunkKind.allCases.map { kind in junk(kind, groups.first { $0.kind == kind }) } + settings
            + apps.map(app)
    }

    // MARK: Setups

    /// Picking a setup opens it, with the usual question first when something would close.
    static func setup(_ setup: WorkSetup) -> SearchTarget {
        SearchTarget(
            id: "setup." + setup.id.uuidString, title: setup.name, word: t("Setup"),
            look: .vessel(.appWindow, level: 62, color: .water), room: .setup,
            request: SetupRoomView.openRequest + setup.id.uuidString, hint: t("Buka setupnya"))
    }

    // MARK: Apps

    static func app(_ app: AppInfo) -> SearchTarget {
        SearchTarget(
            id: "app." + app.url.path, title: app.name, look: .app(app), room: .apps, page: "installed", request: app.bundleID,
            hint: t("Buka rinciannya"))
    }

    /// The app, its cache and "Hapus", side by side.
    static func row(for app: AppInfo) -> [SearchTarget] {
        var row = [Self.app(app)]
        if app.cacheBytes != 0 {
            row.append(SearchTarget(
                id: "cache." + app.url.path, title: app.cacheBytes.map(size) ?? t("Cache"), word: app.cacheBytes == nil ? "" : t("Cache"),
                look: .vessel(.fileStack, level: 74, color: .sand2), room: .cleanup, page: "clean", request: "junk.cache",
                hint: t("Cache %@", app.name)))
        }
        if !app.isProtected {
            row.append(SearchTarget(
                id: "uninstall." + app.url.path, title: t("Hapus"), look: .solid(.trash2), room: .apps, page: "installed",
                request: app.bundleID, uninstall: app.url, hint: t("Lihat dulu apa aja yang ikut kehapus")))
        }
        return row
    }

    /// Two digits below 10 GB, as in the design: "1,32 GB".
    private static func size(_ bytes: Int64) -> String {
        let isSmall = (1_000_000_000..<10_000_000_000).contains(bytes)
        return isSmall ? Fmt.number(Double(bytes) / 1e9, digits: 2) + " GB" : Fmt.bytes(bytes)
    }

    // MARK: Junk

    static func junk(_ kind: JunkKind, _ group: JunkGroup?) -> SearchTarget {
        let (name, vessel, color, aliases): (String, VesselKind, Color, [String]) =
            switch kind {
            case .cache: (t("Cache"), .fileStack, .sand1, ["Log", "Sampah", "Junk", "Temporary files"])
            case .project: (t("Proyek"), .folderCode, .sand2, ["Project", "Sisa proyek", "Folder proyek", "node_modules", "target", "Build"])
            case .developer: (t("Developer"), .codeXml, .sand3, ["Pengembang", "Gradle", "Cargo", "npm", "Xcode", "Homebrew"])
            case .installer: (t("Installer"), .disc3, .sand4, ["Pemasang", "dmg", "pkg", "Xcode.xip"])
            case .aiTools: (t("Alat AI"), .bot, .sand5, ["AI tools", "Kecerdasan buatan", "Model"])
            case .largeFiles: (t("File besar"), .fileArchive, .sand1, ["Large files", "Big files", "File gede"])
            case .phoneBackup: (t("iPhone"), .smartphone, .sand1, ["Cadangan", "Backup", "iPad", "HP"])
            case .mail: (t("Mail"), .mail, .sand1, ["Lampiran", "Attachments", "Email", "Surat"])
            }
        let bytes = group?.state == .ready ? group?.bytes ?? 0 : 0
        return SearchTarget(
            id: "junk." + kind.rawValue, title: bytes > 0 ? Fmt.bytes(bytes) : name, word: bytes > 0 ? name : "",
            look: .vessel(vessel, level: bytes > 0 ? fill(bytes) : 0, color: color), room: .cleanup, page: "clean",
            request: "junk." + kind.rawValue, aliases: aliases, name: name)
    }

    /// 1 GB looks like a little, 31 GB nearly full.
    private static func fill(_ bytes: Int64) -> Double { min(92, max(8, 15 * (Double(bytes) / 1e9).squareRoot())) }

    // MARK: Rooms and pages

    static var pages: [SearchTarget] {
        func page(
            _ room: Room, _ id: String?, _ title: String, _ kind: VesselKind, _ level: Double = 60, _ color: Color = .water,
            aliases: [String]
        ) -> SearchTarget {
            SearchTarget(
                id: "page.\(room.rawValue).\(id ?? "main")", title: title, look: .vessel(kind, level: level, color: color),
                room: room, page: id, aliases: aliases)
        }
        return [
            page(.summary, nil, t("Ringkas"), .gauge, 64, aliases: ["Summary", "Overview", "Home", "Beranda"]),
            page(.battery, "now", t("Baterai"), .batteryMedium, 64, aliases: ["Battery", "Sekarang", "Now", "Batas ngecas", "Charge limit", "Charging", "Cas", "Watt", "Adaptor"]),
            page(.battery, "schedule", t("Jadwal"), .calendarClock, 46, aliases: ["Schedule", "Aturan", "Rules", "Jam", "Rumah", "Kerja"]),
            page(.battery, "history", t("Riwayat"), .history, 60, aliases: ["History", "Grafik", "Chart", "Kesehatan baterai", "Battery health", "Cycle"]),
            page(.battery, "saver", t("Hemat daya"), .zap, 30, aliases: ["Low power mode", "Power saving", "Irit", "Batas watt", "Perlambat app", "Slow down", "App lambat"]),
            page(.cleanup, "clean", t("Bersihkan"), .eraser, 70, .sand2, aliases: ["Bisa dikuras", "Kuras", "Clean", "Cleanup", "Storage", "Penyimpanan", "Disk"]),
            page(.cleanup, "duplicates", t("File kembar"), .copy, 60, .sand2, aliases: ["Duplicates", "Duplikat", "Foto mirip", "Similar photos"]),
            page(.cleanup, "map", t("Peta ruang"), .hardDrive, 80, aliases: ["Space map", "Disk map", "Ukuran folder", "Folder size"]),
            page(.apps, "installed", t("Aplikasi"), .appWindow, 60, aliases: ["Apps", "Applications", "Terpasang", "Installed", "Hapus app", "Uninstall"]),
            page(.apps, "updates", t("Update"), .refreshCw, 46, aliases: ["Updates", "Pembaruan", "Perbarui", "Upgrade", "Versi baru"]),
            page(.apps, "leftovers", t("Sisa app"), .folderX, 40, .sand2, aliases: ["Leftovers", "Orphans", "Bekas app"]),
            page(.mac, "performance", t("Kinerja"), .cpu, 40, aliases: ["Performance", "Prosesor", "CPU", "Memori", "Memory", "RAM", "Login items", "Snapshot"]),
            page(.mac, "ssd", t("SSD"), .hardDrive, 40, aliases: ["Disk", "SSD luar", "External", "Kesehatan SSD", "SSD health", "Tulisan disk", "Disk writes", "TRIM"]),
            SearchTarget(
                id: "page.mac.ssd.eject", title: t("Cabut SSD"), look: .solid(.hardDrive), room: .mac, page: "ssd",
                request: "ssd.external", aliases: ["Eject", "Lepas SSD", "Unmount", "Cabut disk"]),
            page(.mac, "protection", t("Pengaman"), .shieldCheck, 90, aliases: ["Protection", "Security", "Keamanan", "Firewall", "FileVault", "Update macOS"]),
            page(.mac, "apple", t("Fitur Apple"), .sparkles, 60, aliases: ["Apple features", "Apple Intelligence", "Siri", "Analitik", "Iklan"]),
            page(.setup, nil, t("Setup"), .appWindow, 62, aliases: ["Work setup", "Template", "Setup kerja", "Mode kerja"]),
            page(.tools, "cooler", t("Pendingin"), .thermometer, 50, aliases: ["Alat", "Tools", "Cooler", "Cooling", "Kipas", "Fan", "Suhu", "Temperature", "FunCooler"]),
            SearchTarget(
                id: "page.tools.cooler.rules", title: t("Aturan pendingin"), look: .solid(.slidersHorizontal), room: .tools, page: "cooler",
                request: CoolerPage.rulesRequest, aliases: ["Aturan", "Cooler rules", "Tingkat", "Senyap malam", "Lampu pendingin"]),
            SearchTarget(
                id: "page.tools.cooler.places", title: t("Tempat pendingin"), look: .solid(.thermometer), room: .tools, page: "cooler",
                request: CoolerPage.placesRequest, aliases: ["Tempat", "Places", "Wi-Fi", "Embun", "Ruang AC", "Ikut cuaca"]),
            page(.settings, "main", t("Setelan"), .slidersHorizontal, 60, aliases: ["Settings", "Preferences", "Pengaturan"]),
        ]
    }

    // MARK: Settings

    static var settings: [SearchTarget] {
        func setting(_ id: String, _ title: String, _ kind: VesselKind, _ aliases: [String]) -> SearchTarget {
            // A setting has a page of its own, or is a tile that the home page points out on request.
            let route = SettingsRoute("settings." + id)
            return SearchTarget(
                id: "settings." + id, title: title, word: t("Setelan"), look: .solid(kind), room: .settings,
                page: route?.page, request: route?.tile == nil ? nil : "settings." + id, aliases: aliases)
        }
        return [
            setting("mascot", t("Maskot"), .circle, ["Mascot", "Oyen", "Peliharaan", "Pet"]),
            setting("island", t("Halaman island"), .appWindow, ["Island pages", "Notch"]),
            setting("islandBehaviour", t("Cara island tampil"), .slidersHorizontal, [
                "Always on", "Selalu tampil", "Selalu nyala", "Island behaviour", "Pin", "Sematkan", "Full screen", "Layar penuh", "Lyrics", "Lirik",
            ]),
            setting("launch", t("Nyala otomatis"), .power, ["Launch at login", "Start at login", "Buka pas login"]),
            setting("cleanSchedule", t("Jadwal kuras"), .calendarDays, ["Clean schedule", "Automatic cleaning", "Kuras otomatis"]),
            setting("notifications", t("Notifikasi"), .bell, ["Notifications", "Pemberitahuan"]),
            setting("sounds", t("Suara"), .volume2, ["Sound", "Sounds"]),
            setting("language", t("Bahasa"), .languages, ["Language", "English", "Indonesia"]),
            setting("appearance", t("Tampilan"), .sunMoon, ["Appearance", "Theme", "Dark mode", "Mode gelap", "Terang"]),
            setting("permissions", t("Izin"), .shieldCheck, [
                "Permission", "Permissions", "Allow", "Akses disk", "Full disk access", "Izin disk", "Accessibility", "Automation",
                "Screen recording",
            ]),
            setting("batteryAccess", t("Izin baterai"), .plugZap, ["Battery permission", "Helper", "Pembantu"]),
            setting("excluded", t("Dilewati"), .folderX, ["Excluded", "Exclusions", "Pengecualian", "Ignore"]),
            setting("history", t("Riwayat kuras"), .scrollText, ["Cleaning history", "Catatan"]),
            setting("version", t("Versi Awet"), .refreshCw, ["Version", "About", "Tentang", "Update Awet"]),
            SearchTarget(
                id: "settings.report", title: t("Laporan masalah"), word: t("Setelan"), look: .solid(.copy), room: .settings,
                page: "update", aliases: ["Report", "Problem", "Bug", "Crash", "Error", "Laporan", "Support"]),
            setting("uninstall", t("Copot Awet"), .trash2, ["Uninstall Awet", "Hapus Awet", "Remove Awet"]),
            SearchTarget(
                id: "settings.licenses", title: t("Lisensi"), word: t("Setelan"), look: .solid(.fileText), room: .settings,
                page: "licenses", aliases: ["Licenses", "Open source", "Credits"]),
        ]
    }

    /// What an empty search offers after the things opened last.
    static let useful = [
        "page.cleanup.clean", "page.battery.now", "page.apps.installed", "page.apps.updates", "page.battery.schedule", "page.cleanup.map",
    ]
}
