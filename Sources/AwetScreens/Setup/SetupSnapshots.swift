import AwetCore
import AwetUI
import SwiftUI

/// Every state of the room, for `Awet --snapshot`. Demo services only.
@MainActor
enum SetupSnapshots {
    static func register(in registry: RoomRegistry) {
        add(registry, "setup", .active)
        add(registry, "setup-kosong", .empty)
        add(registry, "setup-satu", .ready, prepare: { $0.setups = Array($0.setups.prefix(1)) })
        add(registry, "setup-banyak", .active, prepare: { demo in
            demo.setups = (0..<3).flatMap { round in
                demo.setups.map { setup in
                    var copy = setup
                    copy.id = round == 0 ? setup.id : UUID()
                    if round > 0 { copy.name = "\(setup.name) dengan nama yang panjang sekali \(round)" }
                    return copy
                }
            }
        })
        add(registry, "setup-tawaran", .offer)
        add(registry, "setup-dihapus", .ready, prepare: { demo in
            demo.deleted = demo.setups.removeLast()
        })
        add(registry, "setup-gagal-simpan", .ready, prepare: { $0.lastError = t("Setup-nya gagal disimpan. Cek ruang disk, terus coba lagi.") })
        add(registry, "setup-lebar", .active, size: CGSize(width: 1280, height: 900))

        editor(registry, "setup-ubah", prepare: withLayout)
        editor(registry, "setup-ubah-tanpa-letak")
        editor(registry, "setup-ubah-kosong", prepare: { $0.setups[0] = WorkSetup(id: $0.setups[0].id, name: "Setup baru") })
        editor(registry, "setup-ubah-mode-saja", prepare: {
            $0.setups[0] = WorkSetup(id: $0.setups[0].id, name: "Baca", mode: MacMode(chargeLimit: 60, keepAwake: true))
        })
        editor(registry, "setup-ubah-banyak", prepare: { demo in
            demo.setups[0].name = "Ngoding proyek toko online yang namanya panjang banget sampai kepotong"
            demo.setups[0].items = (1...12).map { SetupItem(.folder(path: "/Users/demo/proyek-nomor-\($0)")) }
        })
        editor(registry, "setup-ubah-dua-layar", prepare: { demo in
            let displays = [DisplayReference(id: "satu", name: "Layar utama"), DisplayReference(id: "demo-layar", name: "Layar meja")]
            let apps = SetupEdit.apps(demo.setups[0].items)
            let frames: [(Int, CGRect)] = [
                (0, CGRect(x: 0, y: 25, width: 720, height: 875)), (0, CGRect(x: 720, y: 25, width: 720, height: 875)),
                (1, CGRect(x: 0, y: 25, width: 1920, height: 600)), (1, CGRect(x: 0, y: 625, width: 1920, height: 455)),
            ]
            demo.setups[0].layouts = [WindowLayout(displays: displays, places: frames.enumerated().map { index, place in
                WindowPlace(app: apps[index % apps.count], displayID: displays[place.0].id, frame: place.1)
            })]
        })
        editor(registry, "setup-izin-jendela", state: .noAccessibility, prepare: withLayout)
        editor(registry, "setup-terminal", card: { .terminal(SetupEdit.groups($0.items).last?.id) })
        editor(registry, "setup-pemicu", card: { .trigger($0.triggers.first?.id) })
        editor(registry, "setup-lokasi-ditolak", state: .noLocation, card: { _ in .trigger(nil) }, prepare: { demo in
            demo.setups[0].triggers = []
        })
        editor(registry, "setup-pemicu-wifi", state: .noLocation, card: { .trigger($0.triggers.first?.id) }, prepare: { demo in
            demo.setups[0].triggers = [SetupTrigger(kind: .wifi(name: "Kampus"), start: .atOnce)]
        })
        editor(registry, "setup-pilihan", card: { _ in .options })
        editor(registry, "setup-mode", card: { _ in .mode })
        editor(registry, "setup-kept", card: { _ in .kept })
        editor(registry, "setup-tambah", card: { _ in .add })
        editor(registry, "setup-isi", card: { .entries(SetupEdit.groups($0.items)[0].id) })

        add(registry, "setup-rekam", .ready, flow: { SetupFlow(setups: $0, route: .record) })
        add(registry, "setup-ganti", .beforeSwitch, flow: { setups in
            let flow = SetupFlow(setups: setups)
            Task { await flow.start(setups.setups[1].id) }
            return flow
        })
        add(registry, "setup-ganti-file", .importedCommands, flow: { setups in
            let flow = SetupFlow(setups: setups)
            Task { await flow.start(setups.setups[0].id) }
            return flow
        })
        add(registry, "setup-tutup-lain", .active, prepare: { demo in
            let others = [("com.hnc.Discord", "Discord"), ("com.spotify.client", "Spotify"), ("com.figma.Desktop", "Figma"), ("com.apple.Notes", "Catatan")]
            demo.offers = [SetupOffer(
                setupID: demo.setups[0].id, name: demo.setups[0].name,
                reason: .closeOthers(others.map { AppReference(bundleID: $0.0, name: $0.1) }), expires: .distantFuture)]
        }, flow: { setups in
            let flow = SetupFlow(setups: setups)
            if let offer = setups.offers.first { Task { await flow.accept(offer.id) } }
            return flow
        })
        add(registry, "setup-buka", .opening)
        add(registry, "setup-kurang", .missingItem, flow: { SetupFlow(setups: $0, route: .report) })
        add(registry, "setup-masih-kebuka", .missingItem, prepare: { demo in
            demo.lastReport?.closes = [("com.hnc.Discord", "Discord"), ("com.microsoft.Word", "Microsoft Word")].map {
                SetupReport.Closed(app: AppReference(bundleID: $0.0, name: $0.1), outcome: .stayedOpen)
            }
            demo.lastReport?.windows = .placed(1, of: 3)
        }, flow: { SetupFlow(setups: $0, route: .report) })
        add(registry, "setup-beresin", .missingItem, flow: { setups in
            SetupFlow(setups: setups, route: .report, card: .fix(setups.setups[0].items[2].id))
        })
    }

    private static func withLayout(_ demo: DemoSetups) {
        let apps = SetupEdit.apps(demo.setups[0].items)
        let terminal = AppReference(bundleID: "com.apple.Terminal", name: "Terminal")
        let display = DisplayReference(id: "demo-layar", name: "Layar meja")
        let places: [(AppReference, CGRect)] = [
            (terminal, CGRect(x: 0, y: 0, width: 600, height: 900)), (apps[1], CGRect(x: 600, y: 0, width: 840, height: 500)),
            (apps[0], CGRect(x: 600, y: 500, width: 420, height: 400)), (apps[1], CGRect(x: 1020, y: 500, width: 420, height: 400)),
        ]
        demo.setups[0].layouts = [WindowLayout(displays: [display], places: places.map {
            WindowPlace(app: $0.0, displayID: display.id, frame: $0.1)
        })]
    }

    private static func editor(
        _ registry: RoomRegistry, _ name: String, state: DemoSetups.State = .ready,
        card: (@MainActor (WorkSetup) -> SetupFlow.Card)? = nil, prepare: (@MainActor (DemoSetups) -> Void)? = nil
    ) {
        add(registry, name, state, prepare: prepare, flow: { setups in
            let setup = setups.setups[0]
            return SetupFlow(setups: setups, route: .editor(setup.id), card: card.map { $0(setup) })
        })
    }

    private static func add(
        _ registry: RoomRegistry, _ name: String, _ state: DemoSetups.State, size: CGSize = Metrics.windowSize,
        prepare: (@MainActor (DemoSetups) -> Void)? = nil, flow: (@MainActor (any SetupService) -> SetupFlow)? = nil
    ) {
        registry.snapshot(name, size: size) {
            let demo = DemoSetups(state)
            prepare?(demo)
            // A registry of its own, so the page starts where the picture needs it.
            let own = RoomRegistry()
            own.add(.setup) { SetupRoomView(initial: flow) }
            let navigator = Navigator()
            navigator.open(.setup)
            return ShellView(services: Demo.services(setups: demo), registry: own, navigator: navigator, isSnapshot: true, reduceMotion: true)
        }
    }
}
