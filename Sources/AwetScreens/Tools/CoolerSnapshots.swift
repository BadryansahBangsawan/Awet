import AwetCore
import AwetUI
import SwiftUI

/// Pictures of every state of the Pendingin page: `Awet --snapshot alat…`.
@MainActor
enum CoolerSnapshots {
    static func register(in registry: RoomRegistry) {
        func add(_ name: String, _ change: @escaping @MainActor (DemoCooler, DemoSystem) -> Void = { _, _ in }) {
            registry.snapshot(name, room: .tools) { services(change) }
        }
        add("alat")
        add("alat-embun") { cooler, system in
            cooler.chip = ChipTemperature(cpuC: 71, gpuC: 66)
            cooler.reading = CoolerReading(date: Demo.now, plateC: 29, hotC: 38, rpm: 3400, watts: 2)
            cooler.output = .fanOnly
            cooler.holds = [.dew]
            cooler.air = CoolerAir(source: .weather, dewPointC: 27, lowestPlateC: 29)
            cooler.currentPlace = CoolerPlace(wifi: "Kafe", air: .weather)
            system.vitals?.systemWatts = 19
        }
        add("alat-sambung") { cooler, _ in
            cooler.link = .notFound
            cooler.reading = nil
        }
        add("alat-mencari") { cooler, _ in
            cooler.link = .searching
            cooler.isKnown = false
            cooler.reading = nil
        }
        for (name, link) in [("alat-bluetooth-mati", CoolerLink.bluetoothOff), ("alat-izin", .noPermission), ("alat-putus", .reconnecting), ("alat-gagal", .guardFailed)] {
            add(name) { cooler, _ in
                cooler.link = link
                cooler.reading = nil
            }
        }
        for (name, link) in [
            ("alat-lepas-bluetooth", CoolerLink.bluetoothOff), ("alat-lepas-izin", .noPermission), ("alat-lepas-hilang", .notFound), ("alat-lepas-gagal", .guardFailed),
            ("alat-lepas-putus", .reconnecting),
        ] {
            add(name) { cooler, _ in
                cooler.link = link
                cooler.reading = nil
                cooler.holds = [.outOfReach]
            }
        }
        /// The window with a page below Pendingin open.
        func sub(
            _ name: String, _ place: CoolerPageModel.Place, size: CGSize = Metrics.windowSize,
            draft: ((inout CoolerRules) -> Void)? = nil, card: (@MainActor (CoolerPageModel) -> Void)? = nil, _ change: @escaping @MainActor (DemoCooler, DemoSystem) -> Void = { _, _ in }
        ) {
            registry.snapshot(name, size: size) {
                let services = services(change)
                let model = CoolerPageModel()
                model.open(place)
                if let draft { model.edit(services.cooler, draft) }
                card?(model)
                return Window(services: services, model: model)
            }
        }
        sub("alat-aturan", .rules)
        sub("alat-aturan-diubah", .rules, draft: { rules in
            rules.steps = [46, 57, 64, 72, 90]
            rules.followsBattery = false
            rules.quietAtNight = false
            rules.runsOnBattery = false
            rules.light = false
        })
        sub("alat-aturan-besar", .rules, size: CGSize(width: 1280, height: 900))
        sub("alat-aturan-buang", .rules, draft: { $0.light = false }, card: { $0.asksDiscard = true })
        sub("alat-tempat", .places)
        sub("alat-tempat-kartu", .places, card: { $0.openPlace = "Kampus" })
        sub("alat-tempat-gagal", .places) { cooler, _ in cooler.link = .guardFailed }
        sub("alat-tempat-kosong", .places) { cooler, _ in
            cooler.places = []
            cooler.currentPlace = nil
            cooler.air = .careful
            cooler.outsideDewPointC = nil
        }
        sub("alat-tempat-banyak", .places) { cooler, _ in
            cooler.places = [CoolerPlace(wifi: "Wi-Fi Kantor Lantai Tiga Ruang Rapat Besar Sebelah Pantry 5G", air: .weather)]
                + (1...11).map { CoolerPlace(wifi: "Kafe \($0)", air: $0 % 3 == 0 ? .airConditioned : .weather) }
            cooler.currentPlace = cooler.places[0]
        }
        sub("alat-tempat-izin", .places) { cooler, _ in
            cooler.hasLocationPermission = false
            cooler.currentPlace = nil
            cooler.air = .careful
            cooler.outsideDewPointC = nil
        }
        add("alat-mati") { cooler, _ in
            cooler.link = .idle
            cooler.mode = .off
            cooler.reading = nil
            cooler.output = .off
            cooler.history = []
        }
        add("alat-mati-bluetooth") { cooler, _ in
            cooler.link = .bluetoothOff
            cooler.mode = .off
            cooler.reading = nil
            cooler.output = .off
        }
        add("alat-tanpa-suhu") { cooler, system in
            cooler.chip = nil
            cooler.holds = [.chipUnreadable]
            cooler.output = .fanOnly
            cooler.reading = CoolerReading(date: Demo.now, plateC: 24, hotC: 34, rpm: 3400, watts: 2)
            cooler.history = cooler.history.map { CoolerSample(date: $0.date, chipC: nil, plateC: $0.plateC) }
            system.vitals?.systemWatts = nil
        }
        add("alat-lokasi") { cooler, _ in
            cooler.hasLocationPermission = false
            cooler.currentPlace = nil
            cooler.air = .careful
            cooler.holds = [.dew]
            cooler.output = .fanOnly
            cooler.reading = CoolerReading(date: Demo.now, plateC: 29, hotC: 38, rpm: 3400, watts: 2)
        }
        registry.snapshot("alat-menu-tanpa-wifi") {
            let services = services { cooler, _ in
                cooler.hasLocationPermission = false
                cooler.currentPlace = nil
                cooler.air = .careful
            }
            return Window(services: services, model: CoolerPageModel(), choosesPlace: true)
        }
        registry.snapshot("alat-panjang") {
            let services = services { cooler, _ in
                let wifi = "Wi-Fi Kantor Lantai Tiga Ruang Rapat Besar Sebelah Pantry 5G"
                cooler.chip = ChipTemperature(cpuC: 105, gpuC: 104)
                cooler.reading = CoolerReading(date: Demo.now, plateC: -3, hotC: 59, rpm: 12_800, watts: 40)
                cooler.output = .level(5)
                cooler.holds = [.tooHot]
                cooler.air = CoolerAir(source: .weather, dewPointC: -5, lowestPlateC: 10)
                cooler.currentPlace = CoolerPlace(wifi: wifi, air: .weather, isChosen: true)
            }
            return Window(services: services, model: CoolerPageModel(), choosesPlace: true)
        }
        registry.snapshot("alat-besar", size: CGSize(width: 1280, height: 900)) {
            let navigator = Navigator()
            navigator.open(.tools)
            return ShellView(services: Demo.services(), registry: registry, navigator: navigator, isSnapshot: true, reduceMotion: true)
        }
    }

    private static func services(_ change: @MainActor (DemoCooler, DemoSystem) -> Void) -> AppServices {
        let cooler = DemoCooler()
        let system = DemoSystem()
        system.vitals?.systemWatts = 14
        change(cooler, system)
        var services = Demo.services(cooler: cooler)
        services.system = system
        return services
    }

    /// The window with one page of the room set up by hand.
    private struct Window: View {
        let services: AppServices
        let model: CoolerPageModel
        var choosesPlace = false
        var body: some View {
            let registry = RoomRegistry()
            registry.add(.tools, id: "cooler") { CoolerPage(model: model, choosesPlace: choosesPlace) }
            let navigator = Navigator()
            navigator.open(.tools)
            return ShellView(services: services, registry: registry, navigator: navigator, isSnapshot: true)
        }
    }
}
