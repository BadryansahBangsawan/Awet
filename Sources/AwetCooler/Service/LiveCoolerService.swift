import AwetCore
import Foundation
import Observation

@MainActor @Observable
public final class LiveCoolerService: CoolerService {
    public private(set) var link: CoolerLink = .idle
    public private(set) var isKnown = false
    public private(set) var mode: CoolerMode = .off
    public private(set) var chip: ChipTemperature?
    public private(set) var reading: CoolerReading?
    public private(set) var output: CoolerOutput = .off
    public private(set) var holds: [CoolerHold] = []
    public private(set) var air: CoolerAir = .careful
    public private(set) var outsideDewPointC: Double?
    public private(set) var currentPlace: CoolerPlace?
    public private(set) var places: [CoolerPlace] = []
    public private(set) var hasLocationPermission = false
    public private(set) var rules = CoolerRules()
    public private(set) var history: [CoolerSample] = []

    public init() {}

    public func watch() -> AnyObject { NSObject() }
    public func search() {}
    public func setMode(_ mode: CoolerMode) {}
    public func setRules(_ rules: CoolerRules) {}
    public func setAir(_ air: CoolerPlace.Air?, wifi: String?) {}
    public func requestLocationPermission() {}
    public func openBluetoothSettings() {}
}
