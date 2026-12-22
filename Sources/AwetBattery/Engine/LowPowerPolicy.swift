import Foundation

/// Low Power Mode below a level while on the battery. Never turns off what the user turned on.
package struct LowPowerPolicy: Equatable, Sendable {
    package enum Action: Equatable, Sendable { case turnOn, turnOff }
    private static let release = 5.0
    /// True while the mode is on because of Awet.
    package var owned: Bool

    package init(owned: Bool = false) { self.owned = owned }

    package mutating func step(level: Double, pluggedIn: Bool, below threshold: Int?, isOn: Bool) -> Action? {
        guard let threshold, !pluggedIn, level < Double(threshold) + Self.release else {
            let wasOwned = owned
            owned = false
            return wasOwned && isOn ? .turnOff : nil
        }
        // Owned but off: the user switched it off, so leave it.
        guard !owned, !isOn, level <= Double(threshold) else { return nil }
        owned = true
        return .turnOn
    }
}
