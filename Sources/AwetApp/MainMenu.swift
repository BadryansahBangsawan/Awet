import AppKit
import AwetCore
import AwetScreens

/// The menus at the top of the screen. Cmd+1...5 open rooms, Cmd+, opens Settings, Cmd+K searches.
@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        add(app(target), to: bar, title: "Awet")
        add(edit(), to: bar, title: t("Edit"))
        add(view(target), to: bar, title: t("Lihat"))
        let window = windowMenu()
        add(window, to: bar, title: t("Jendela"))
        NSApp.windowsMenu = window
        let help = helpMenu(target)
        add(help, to: bar, title: t("Bantuan"))
        NSApp.helpMenu = help
        return bar
    }

    private static func add(_ menu: NSMenu, to bar: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        item.submenu = menu
        bar.addItem(item)
    }

    private static func app(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: t("Tentang Awet"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(withTitle: t("Cek pembaruan…"), action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "").target = target
        menu.addItem(.separator())
        let settings = room(.settings, target, key: ",")
        settings.title = t("Setelan…")
        menu.addItem(settings)
        menu.addItem(.separator())
        let services = NSMenu(title: t("Layanan"))
        menu.addItem(withTitle: t("Layanan"), action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Sembunyikan Awet"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = menu.addItem(
            withTitle: t("Sembunyikan yang lain"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: t("Tampilkan semua"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Keluar dari Awet"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    private static func edit() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: t("Urungkan"), action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: t("Ulangi"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Potong"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: t("Salin"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: t("Tempel"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: t("Hapus"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        menu.addItem(withTitle: t("Pilih semua"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return menu
    }

    private static func view(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        for (i, place) in Room.allCases.enumerated() where place != .settings {
            menu.addItem(room(place, target, key: "\(i + 1)"))
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Cari"), action: #selector(AppDelegate.search(_:)), keyEquivalent: "k").target = target
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: t("Tutup"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: t("Kecilkan"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: t("Perbesar"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Bawa semua ke depan"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return menu
    }

    private static func helpMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: t("Salin laporan baterai"), action: #selector(AppDelegate.copyReport(_:)), keyEquivalent: "").target = target
        if FileManager.default.fileExists(atPath: AwetResources.url("Licenses").path) {
            menu.addItem(withTitle: t("Lisensi"), action: #selector(AppDelegate.showLicenses(_:)), keyEquivalent: "").target = target
        }
        return menu
    }

    private static func room(_ room: Room, _ target: AppDelegate, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: room.title, action: #selector(AppDelegate.openRoom(_:)), keyEquivalent: key)
        item.target = target
        item.tag = Room.allCases.firstIndex(of: room) ?? 0
        return item
    }
}
