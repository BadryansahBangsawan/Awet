import AppKit
import AwetCore
import AwetScreens

/// The menu bar menus. Cmd+1...5 open rooms, Cmd+, opens Settings, Cmd+K searches.
@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        add(app(target), to: bar, title: "Awet")
        add(edit(), to: bar, title: t("Edit"))
        add(go(target), to: bar, title: t("Buka"))
        let window = windowMenu()
        add(window, to: bar, title: t("Jendela"))
        NSApp.windowsMenu = window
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
        menu.addItem(.separator())
        let settings = room(.settings, target, key: ",")
        settings.title = t("Setelan…")
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Sembunyikan Awet"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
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
        menu.addItem(withTitle: t("Pilih semua"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return menu
    }

    private static func go(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        for (i, place) in Room.allCases.enumerated() where place != .settings {
            menu.addItem(room(place, target, key: "\(i + 1)"))
        }
        menu.addItem(.separator())
        let search = NSMenuItem(title: t("Cari"), action: #selector(AppDelegate.search(_:)), keyEquivalent: "k")
        search.target = target
        menu.addItem(search)
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: t("Tutup"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: t("Kecilkan"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: t("Perbesar"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        return menu
    }

    private static func room(_ room: Room, _ target: AppDelegate, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: room.title, action: #selector(AppDelegate.openRoom(_:)), keyEquivalent: key)
        item.target = target
        item.tag = Room.allCases.firstIndex(of: room) ?? 0
        return item
    }
}
