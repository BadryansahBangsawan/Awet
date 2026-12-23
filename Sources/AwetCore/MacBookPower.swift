import Foundation

/// Battery and adapter of every MacBook since 2018, from Apple's specification pages (read 2026-12-23).
///
/// Apple publishes no power for charging the battery itself: it says any USB-C adapter is safe and leaves the current to
/// the Mac. So "gentle" is ours: half the battery per hour (0.5C), the low end of what is advised for this kind of cell
/// (0.5C to 1C, 0.8C or less for a long life: batteryuniversity.com, BU-409).
public struct MacBookPower: Sendable, Equatable {
    public let wattHours: Double
    /// The smallest adapter Apple puts in the box of this model.
    public let adapterWatts: Int

    static let known: [String: MacBookPower] = {
        let list: [(models: String, wattHours: Double, adapter: Int)] = [
            // MacBook Air
            ("MacBookAir8,1", 50.3, 30),
            ("MacBookAir8,2 MacBookAir9,1 MacBookAir10,1", 49.9, 30),
            ("Mac14,2 Mac15,12", 52.6, 30),
            ("Mac16,12", 53.8, 30),
            ("Mac17,3", 53.8, 40),
            ("Mac14,15 Mac15,13 Mac16,13", 66.5, 35),
            ("Mac17,4", 66.5, 40),
            // MacBook Pro 13 and 15 inch
            ("MacBookPro15,2 MacBookPro16,2", 58.0, 61),
            ("MacBookPro15,4 MacBookPro16,3 MacBookPro17,1", 58.2, 61),
            ("Mac14,7", 58.2, 67),
            ("MacBookPro15,1 MacBookPro15,3", 83.6, 87),
            // MacBook Pro 14 inch
            ("MacBookPro18,3 MacBookPro18,4 Mac14,5 Mac14,9", 69.6, 67),
            ("Mac15,3", 69.6, 70),
            ("Mac15,6 Mac15,8 Mac15,10 Mac16,1 Mac16,6 Mac16,8 Mac17,2 Mac17,7 Mac17,9 Mac18,1", 72.4, 70),
            ("Mac17,11 Mac17,13", 72.6, 70),
            // MacBook Pro 16 inch
            ("MacBookPro16,1 MacBookPro16,4", 99.8, 96),
            ("MacBookPro18,1 MacBookPro18,2 Mac14,6 Mac14,10 Mac15,7 Mac15,9 Mac15,11", 99.6, 140),
            ("Mac16,5 Mac16,7 Mac17,6 Mac17,8 Mac17,10 Mac17,12", 99.6, 140),
        ]
        var all: [String: MacBookPower] = [:]
        for row in list {
            for model in row.models.split(separator: " ") {
                all[String(model)] = MacBookPower(wattHours: row.wattHours, adapterWatts: row.adapter)
            }
        }
        return all
    }()

    /// A model that is not listed is worked out from the battery it reports. nil when it reports none.
    static func gentleWatts(model: String, designMAh: Int, voltageMV: Int) -> Double? {
        // From 3.3 V when empty to 4.4 V when full.
        let cells = (Double(voltageMV) / 3850).rounded()
        let wattHours = known[model]?.wattHours ?? Double(designMAh) / 1000 * cells * 3.87
        guard wattHours > 0 else { return nil }
        let range = ChargeSettings.wattsRange
        return min(range.upperBound, max(range.lowerBound, (wattHours / 2).rounded()))
    }

    /// Such as "Mac16,12".
    public static let thisModel: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var value = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &value, &size, nil, 0)
        return String(cString: value)
    }()
}

extension BatteryService {
    /// The watt cap that is gentle for this Mac's battery.
    public var gentleWatts: Double? {
        guard let reading = status?.reading else { return nil }
        return MacBookPower.gentleWatts(model: macModel, designMAh: reading.designMAh, voltageMV: reading.voltageMV)
    }
    public var macModel: String { MacBookPower.thisModel }
}
