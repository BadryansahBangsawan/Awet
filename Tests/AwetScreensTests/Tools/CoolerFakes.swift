import AwetCore
import Observation

/// The cooler of the drawings, counting who watches it and what it is told.
@MainActor
@Observable
final class CountingCooler: CoolerService {
    private let demo = DemoCooler()
    @ObservationIgnored private(set) var watchers = 0
    @ObservationIgnored private(set) var modes: [CoolerMode] = []
    @ObservationIgnored private(set) var searches = 0
    @ObservationIgnored private(set) var unplugged = 0
    @ObservationIgnored private(set) var settingsOpened = 0
    @ObservationIgnored private(set) var airs: [CoolerPlace.Air?] = []
    @ObservationIgnored private(set) var airNames: [String?] = []
    @ObservationIgnored var ruled: [CoolerRules] = []
    @ObservationIgnored private(set) var locationRequests = 0

    var link: CoolerLink { get { demo.link } set { demo.link = newValue } }
    var isKnown: Bool { demo.isKnown }
    var mode: CoolerMode { demo.mode }
    var chip: ChipTemperature? { demo.chip }
    var reading: CoolerReading? { demo.reading }
    var output: CoolerOutput { demo.output }
    var holds: [CoolerHold] { get { demo.holds } set { demo.holds = newValue } }
    var air: CoolerAir { demo.air }
    var outsideDewPointC: Double? { demo.outsideDewPointC }
    var currentPlace: CoolerPlace? { demo.currentPlace }
    var places: [CoolerPlace] { demo.places }
    var hasLocationPermission: Bool { demo.hasLocationPermission }
    func forgetLocationPermission() { demo.hasLocationPermission = false; demo.currentPlace = nil; demo.air = .careful }
    var rules: CoolerRules { demo.rules }
    var history: [CoolerSample] { demo.history }

    func watch() -> AnyObject {
        watchers += 1
        return Token { [weak self] in self?.watchers -= 1 }
    }
    func search() {
        searches += 1
        demo.search()
    }
    func setMode(_ mode: CoolerMode) {
        modes.append(mode)
        demo.setMode(mode)
    }
    func confirmUnplugged() {
        unplugged += 1
        demo.confirmUnplugged()
    }
    func setRules(_ rules: CoolerRules) {
        ruled.append(rules)
        demo.setRules(rules)
    }
    func setAir(_ air: CoolerPlace.Air?, wifi: String?) {
        airs.append(air)
        airNames.append(wifi)
        demo.setAir(air, wifi: wifi)
    }
    func requestLocationPermission() {
        locationRequests += 1
        demo.requestLocationPermission()
    }
    func openBluetoothSettings() { settingsOpened += 1 }
}

/// A Mac that counts who reads its vitals.
@MainActor
@Observable
final class CountingMac: SystemService {
    @ObservationIgnored private(set) var watchers = 0
    var vitals: SystemVitals?
    var topProcesses: [ProcessUse] = []
    var loginItems: [LoginItem] = []
    var snapshotCount = 0
    var protection: [ProtectionCheck] = []

    func startVitals() -> AnyObject {
        watchers += 1
        return Token { [weak self] in self?.watchers -= 1 }
    }
    func refreshProcesses() async {}
    func refreshLoginItems() async {}
    func setLoginItem(_ id: String, enabled: Bool) async -> LoginItemChange { .done }
    func refreshProtection() async {}
    func refreshSnapshots() async {}
    func fix(_ kind: ProtectionCheck.Kind) {}
    func deleteSnapshots() async -> Bool { true }
    func openAppleFeature(_ id: String) {}
}

/// Says when it is let go.
private final class Token {
    private let released: @MainActor () -> Void
    init(_ released: @escaping @MainActor () -> Void) { self.released = released }
    deinit { MainActor.assumeIsolated { released() } }
}
