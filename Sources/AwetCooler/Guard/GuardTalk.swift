import AwetCore
import Foundation

/// Awet to the guard, one JSON object per line on its standard input. Sent on every change and every 2 seconds, because
/// the guard turns the cooler off when it hears nothing for `GuardTalk.patience`.
public struct GuardOrder: Codable, Sendable, Equatable {
    /// Rises by one per order. The report repeats it, so Awet knows what was heard.
    public var number: Int
    public var output: CoolerOutput
    /// nil is the careful 29. The guard never goes below `GuardTalk.coldestLimit`.
    public var lowestPlateC: Double?
    public var light: Bool?
    /// The cooler found before. Without one the guard connects to nothing until `searches` is true.
    public var cooler: UUID?
    /// Looks for a new cooler for 15 seconds. True only in the one order that starts the search.
    public var searches: Bool
    /// Off, checked, and the connection given up.
    public var letsGo: Bool
    public init(
        number: Int, output: CoolerOutput, lowestPlateC: Double?, light: Bool? = nil, cooler: UUID? = nil, searches: Bool = false,
        letsGo: Bool = false
    ) {
        self.number = number
        self.output = output
        self.lowestPlateC = lowestPlateC
        self.light = light
        self.cooler = cooler
        self.searches = searches
        self.letsGo = letsGo
    }
}

/// The guard to Awet, one JSON object per line on its standard output: on every reading and every change.
public struct GuardReport: Codable, Sendable, Equatable {
    /// Of the last order it heard; 0 before the first.
    public var number: Int
    public var link: CoolerLink
    public var cooler: UUID?
    public var reading: CoolerReading?
    /// What the cooler was really told, after the guard's own limits.
    public var output: CoolerOutput
    /// Only the guard's own: `.dew`, `.tooHot`, `.noEffect`.
    public var holds: [CoolerHold]
    /// 0 W was read after the last off.
    public var isOffChecked: Bool
    public init(
        number: Int, link: CoolerLink, cooler: UUID? = nil, reading: CoolerReading? = nil, output: CoolerOutput = .off,
        holds: [CoolerHold] = [], isOffChecked: Bool = false
    ) {
        self.number = number
        self.link = link
        self.cooler = cooler
        self.reading = reading
        self.output = output
        self.holds = holds
        self.isOffChecked = isOffChecked
    }
}

public enum GuardTalk {
    public static let patience: TimeInterval = 10
    public static let renewal: TimeInterval = 2
    public static let coldestLimit = CoolerAir.plateLimitsC.lowerBound
    public static let carefulLimit = CoolerAir.carefulPlateC
}
