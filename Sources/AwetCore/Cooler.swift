import Foundation
import Observation

public enum CoolerMode: String, Codable, Sendable, CaseIterable { case automatic, silent, maximum, off }

/// What the cooler does or should do.
public enum CoolerOutput: Codable, Sendable, Equatable {
    case off
    case fanOnly
    /// 1...5
    case level(Int)

    public static let watts = [8, 14, 18, 25, 40]
    /// Watts the maker's levels take, measured on the owner's cooler.
    public var expectedWatts: Int {
        switch self {
        case .off: 0
        case .fanOnly: 2
        case .level(let level): Self.watts[min(max(level, 1), 5) - 1]
        }
    }
}

/// One answer of the cooler, about one a second.
public struct CoolerReading: Codable, Sendable, Equatable {
    public var date: Date
    /// The cold side, against the Mac.
    public var plateC: Int
    public var hotC: Int
    public var rpm: Int
    public var watts: Int
    public init(date: Date, plateC: Int, hotC: Int, rpm: Int, watts: Int) {
        self.date = date
        self.plateC = plateC
        self.hotC = hotC
        self.rpm = rpm
        self.watts = watts
    }
}

public enum CoolerLink: String, Codable, Sendable {
    /// Nobody asked for it yet, or let go because the mode is off.
    case idle
    case bluetoothOff, noPermission
    case searching, notFound
    case connected
    /// Lost, and waiting for it to come back.
    case reconnecting
    /// The guard could not be kept running.
    case guardFailed
}

/// Why the cooler does less than the mode asks.
public enum CoolerHold: String, Codable, Sendable {
    /// It was running when the connection was lost, so it may still be cold, and nobody can hold it at the dew limit.
    case outOfReach
    /// The plate would get wet.
    case dew
    case weakAdapter, chipUnreadable, onBattery, night
    /// Two minutes of fan after the work.
    case drying
    /// The cooler does not do what it is told.
    case noEffect
    /// Its hot side is too hot.
    case tooHot
}

public struct ChipTemperature: Sendable, Equatable {
    public var cpuC: Double?
    public var gpuC: Double?
    public var hottestC: Double? { [cpuC, gpuC].compactMap { $0 }.max() }
    public init(cpuC: Double? = nil, gpuC: Double? = nil) {
        self.cpuC = cpuC
        self.gpuC = gpuC
    }
}

public protocol ChipThermometer: Sendable {
    /// Blocks for a moment: call it on a dispatch queue. nil when no sensor can be read.
    func read() -> ChipTemperature?
}

public struct CoolerPlace: Codable, Sendable, Equatable, Identifiable {
    public enum Air: String, Codable, Sendable, CaseIterable { case airConditioned, weather }
    public var id: String { wifi }
    public var wifi: String
    public var air: Air
    /// False while Awet chose the air itself.
    public var isChosen: Bool
    public init(wifi: String, air: Air, isChosen: Bool = false) {
        self.wifi = wifi
        self.air = air
        self.isChosen = isChosen
    }
}

/// The air around the plate, and what follows from it.
public struct CoolerAir: Sendable, Equatable {
    public enum Source: Sendable, Equatable { case airConditioned, weather, unknown }
    public var source: Source
    /// nil when unknown.
    public var dewPointC: Double?
    public var roomC: Double?
    /// The plate never gets colder than this.
    public var lowestPlateC: Double
    public init(source: Source, dewPointC: Double?, roomC: Double? = nil, lowestPlateC: Double) {
        self.source = source
        self.dewPointC = dewPointC
        self.roomC = roomC
        self.lowestPlateC = lowestPlateC
    }
    /// The plate stays this far above the dew point.
    public static let plateMarginC = 2.0
    /// The lowest plate is never told colder or warmer than this.
    public static let plateLimitsC: ClosedRange<Double> = 10...35
    /// The dew point of the wettest air people live in, plus the margin.
    public static let carefulPlateC = 29.0
    public static let careful = CoolerAir(source: .unknown, dewPointC: nil, lowestPlateC: carefulPlateC)

    /// A room with AC is taken as 25 degrees and 65 %, which is a dew point of 18.
    public static let acRoomC = 25.0
    public static let acHumidity = 65.0
    public static let acDewPointC = 18.0
    public static let airConditionedRoom = CoolerAir(
        source: .airConditioned, dewPointC: acDewPointC, roomC: acRoomC, lowestPlateC: lowestPlate(dewPointC: acDewPointC))

    public static func lowestPlate(dewPointC: Double) -> Double {
        min(max(dewPointC + plateMarginC, plateLimitsC.lowerBound), plateLimitsC.upperBound)
    }
}

public struct CoolerRules: Codable, Sendable, Equatable {
    /// Chip temperatures from which level 1...5 runs, rising.
    public var steps: [Double] = [50, 57, 64, 70, 75]
    public var followsBattery = true
    public var batteryFromC: Double = 35
    public var quietAtNight = true
    public var quietFromMinute = 22 * 60
    public var quietToMinute = 6 * 60
    /// Keeps cooling without a charger.
    public var runsOnBattery = true
    public var light = true
    public init() {}
}

public struct CoolerSample: Codable, Sendable, Equatable {
    public var date: Date
    public var chipC: Double?
    public var plateC: Int?
    public init(date: Date, chipC: Double?, plateC: Int?) {
        self.date = date
        self.chipC = chipC
        self.plateC = plateC
    }
}

/// The FunCooler 6 Max under the Mac.
@MainActor
public protocol CoolerService: AnyObject, Observable {
    var link: CoolerLink { get }
    /// False until a cooler was found once.
    var isKnown: Bool { get }
    var mode: CoolerMode { get }
    var chip: ChipTemperature? { get }
    /// nil without a connection.
    var reading: CoolerReading? { get }
    /// What the cooler was last told.
    var output: CoolerOutput { get }
    /// The weightiest reason first; empty when it does what the mode asks.
    var holds: [CoolerHold] { get }
    var air: CoolerAir { get }
    /// Outside, from the weather service; nil when not asked or not known.
    var outsideDewPointC: Double? { get }
    /// The Wi-Fi the Mac is on, nil without one or without the permission.
    var currentPlace: CoolerPlace? { get }
    var places: [CoolerPlace] { get }
    /// False while macOS hides the Wi-Fi name and the location from Awet.
    var hasLocationPermission: Bool { get }
    var rules: CoolerRules { get }
    /// The last hour, oldest first, at most one a 10 seconds.
    var history: [CoolerSample] { get }

    /// Reads the chip while someone holds the token, also when the cooler is off. Release it to stop.
    func watch() -> AnyObject
    /// Looks for a cooler for 15 seconds. Asks for the Bluetooth permission the first time.
    func search()
    func setMode(_ mode: CoolerMode)
    /// The user pulled the plug of a cooler that is `.outOfReach`: it runs no more.
    func confirmUnplugged()
    func setRules(_ rules: CoolerRules)
    /// nil lets Awet choose again. The current Wi-Fi when `wifi` is nil.
    func setAir(_ air: CoolerPlace.Air?, wifi: String?)
    func requestLocationPermission()
    func openBluetoothSettings()
}

extension CoolerService {
    /// Held back by the air outside, in a place whose air nobody chose. With AC the plate may get colder, but only the user knows that.
    public var mayBeInAC: Bool {
        holds.first == .dew && air.source != .airConditioned && hasLocationPermission && currentPlace?.isChosen != true
    }
}
