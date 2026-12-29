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
        ] {
            add(name) { cooler, _ in
                cooler.link = link
                cooler.reading = nil
                cooler.holds = [.outOfReach]
            }
        }
        add("alat-mati") { cooler, _ in
            cooler.link = .idle
            cooler.mode = .off
            cooler.reading = nil
            cooler.output = .off
            cooler.history = []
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
            return Menu(services: services)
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

    /// The window with the place menu open.
    private struct Menu: View {
        let services: AppServices
        var body: some View {
            let registry = RoomRegistry()
            registry.add(.tools, id: "cooler") { CoolerPage(choosesPlace: true) }
            let navigator = Navigator()
            navigator.open(.tools)
            return ShellView(services: services, registry: registry, navigator: navigator, isSnapshot: true)
        }
    }
}
