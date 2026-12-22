import AwetCore
import Foundation

/// How long one charge may keep the Mac awake.
enum KeepAwakeLimit {
    /// A charge slower than this gains nothing worth staying awake for.
    private static let slowestWatts = 10.0
    private static let slack = 1.5
    private static let shortest: TimeInterval = 3600
    private static let longest: TimeInterval = 12 * 3600

    /// The missing energy at the slowest useful power, or at the user's cap when that is lower, and half as long again.
    static func seconds(for reading: BatteryReading, limit: Int, cap: Double?) -> TimeInterval {
        let hours = reading.missingWattHours(to: Double(limit)) / min(slowestWatts, cap ?? slowestWatts)
        return min(max(hours * 3600 * slack, shortest), longest)
    }
}

extension BatteryReading {
    func missingWattHours(to level: Double) -> Double {
        let missing = level / 100 * Double(rawMaxMAh) - Double(rawCurrentMAh)
        return max(0, missing) * Double(voltageMV) / 1_000_000
    }
}
