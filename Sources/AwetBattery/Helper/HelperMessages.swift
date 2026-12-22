import AwetCore
import Foundation

package enum HelperInfo {
    package static let label = "com.awet.helper"
    package static let appIdentifier = "com.awet.app"
    /// Raise by one whenever the helper or its messages change. The app then offers to replace an older helper.
    package static let build = 4
}

/// Everything the app may ask of the helper. There is no way to name a key or a value.
package enum HelperCommand: Codable, Sendable, Equatable {
    case apply(ChargeSettings)
    case setMode(PowerMode)
    case saveRules([ChargeRule])
    case setLowPowerMode(below: Int?)
    case retry
    /// Charging goes back to normal and stays there until the helper is removed or two minutes pass.
    case prepareForRemoval
}

package struct HelperSnapshot: Codable, Sendable, Equatable {
    package var build = HelperInfo.build
    package var status: BatteryStatus?
    /// nil: the helper has no choices yet and controls nothing.
    package var settings: ChargeSettings?
    package var rules: [ChargeRule]
    package var lowPowerModeBelow: Int?
    package var lastCommand: ChargeCommand?
}

package struct HistoryPage: Codable, Sendable, Equatable {
    package var samples: [BatterySample]
    package var events: [BatteryEvent]
}

/// Data is JSON of the types above, checked again on the helper's side.
@objc(AwetHelperXPC) package protocol HelperXPC {
    func snapshot(reply: @escaping (Data?) -> Void)
    func send(_ command: Data, reply: @escaping (Bool) -> Void)
    func history(samplesSince: Date, eventsSince: Date, reply: @escaping (Data?) -> Void)
}

extension HelperCommand {
    static let largestMessage = 64 * 1024
    static let mostRules = 50

    /// nil when the message is not one the helper accepts. Values are pulled into range, never trusted.
    package static func decode(_ data: Data) -> HelperCommand? {
        guard data.count <= largestMessage, let command = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return command.checked
    }

    private var checked: HelperCommand? {
        switch self {
        case .apply(let settings): return .apply(settings.checked)
        case .saveRules(let rules):
            guard rules.count <= Self.mostRules, Set(rules.map(\.id)).count == rules.count,
                  rules.allSatisfy(\.isSound) else { return nil }
            return self
        case .setLowPowerMode(let level?): return (5...95).contains(level) ? self : nil
        case .setMode, .setLowPowerMode, .retry, .prepareForRemoval: return self
        }
    }
}

extension ChargeSettings {
    var checked: ChargeSettings {
        var result = self
        result.safeFloor = min(max(safeFloor, 10), 30)
        result.heatLimitC = min(max(heatLimitC, 30), 50)
        result.heatReleaseC = max(heatReleaseC, 25)
        return result.normalized
    }
}

extension ChargeRule {
    var isSound: Bool {
        !days.isEmpty && days.isSubset(of: Set(1...7)) && (0..<1440).contains(startMinute) && (0...1440).contains(endMinute)
            && ChargeSettings.limitRange.contains(limit) && (0..<limit).contains(resume)
    }
}
