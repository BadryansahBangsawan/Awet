import Foundation
import Observation

/// The states of the approved drawings.
@MainActor @Observable
public final class DemoCooler: CoolerService {
    public var link: CoolerLink = .connected
    public var isKnown = true
    public var mode: CoolerMode = .automatic
    public var chip: ChipTemperature? = ChipTemperature(cpuC: 62, gpuC: 55)
    public var reading: CoolerReading? = CoolerReading(date: Demo.now, plateC: 20, hotC: 41, rpm: 3900, watts: 14)
    public var output: CoolerOutput = .level(2)
    public var holds: [CoolerHold] = []
    public var air = CoolerAir(source: .airConditioned, dewPointC: 18, roomC: 25, lowestPlateC: 20)
    public var outsideDewPointC: Double? = 27
    public var currentPlace: CoolerPlace? = CoolerPlace(wifi: "Rumah", air: .airConditioned, isChosen: true)
    public var places = [
        CoolerPlace(wifi: "Rumah", air: .airConditioned, isChosen: true), CoolerPlace(wifi: "Kampus", air: .airConditioned, isChosen: true),
        CoolerPlace(wifi: "Hotspot HP", air: .weather),
    ]
    public var hasLocationPermission = true
    public var rules = CoolerRules()
    public var history: [CoolerSample] = (0...60).map { minute in
        let bump = 14 * exp(-pow(Double(minute - 19) / 9, 2))
        return CoolerSample(
            date: Demo.now.addingTimeInterval(Double(minute - 60) * 60), chipC: 54 + bump + Double(minute) / 12, plateC: minute < 12 ? 22 : 20)
    }

    public init() {}

    public func watch() -> AnyObject { NSObject() }
    public func search() { link = .searching }
    public func setMode(_ mode: CoolerMode) { self.mode = mode }
    public func confirmUnplugged() { holds.removeAll { $0 == .outOfReach } }
    public func setRules(_ rules: CoolerRules) { self.rules = rules }
    public func setAir(_ air: CoolerPlace.Air?, wifi: String?) {
        guard let name = wifi ?? currentPlace?.wifi else {
            // Without a Wi-Fi name the choice is kept for this network only, and shows in the air alone.
            self.air = air == .airConditioned
                ? .airConditionedRoom
                : outsideDewPointC.map { CoolerAir(source: .weather, dewPointC: $0, lowestPlateC: CoolerAir.lowestPlate(dewPointC: $0)) }
                    ?? .careful
            return
        }
        guard let i = places.firstIndex(where: { $0.wifi == name }) else { return }
        places[i].air = air ?? .weather
        places[i].isChosen = air != nil
        if name == currentPlace?.wifi { currentPlace = places[i] }
    }
    public func requestLocationPermission() { hasLocationPermission = true }
    public func openBluetoothSettings() {}
}
