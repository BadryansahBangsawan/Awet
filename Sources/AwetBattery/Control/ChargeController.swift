import Foundation

package enum ChargeCommand: String, Codable, Equatable, Sendable, CaseIterable {
    case allowCharging, stopCharging, connectAdapter, cutAdapter, ledSystem, ledGreen
}

/// What the keys say right now. nil: could not be read, or holds a value Awet does not know.
package struct ControlState: Equatable, Sendable {
    package var chargingAllowed: Bool?
    package var adapterConnected: Bool?
    package init(chargingAllowed: Bool? = nil, adapterConnected: Bool? = nil) {
        self.chargingAllowed = chargingAllowed
        self.adapterConnected = adapterConnected
    }
}

/// Turns commands into writes for the keys this Mac has.
package final class ChargeController {
    private let smc: SMCAccess
    package let hardware: ChargeHardware

    package init(smc: SMCAccess, hardware: ChargeHardware) {
        self.smc = smc
        self.hardware = hardware
    }

    /// False when a write was refused, or when this Mac lacks the control.
    @discardableResult
    package func run(_ command: ChargeCommand) -> Bool {
        let writes = Self.writes(for: command, on: hardware)
        return !writes.isEmpty && writes.map(smc.perform).allSatisfy { $0 }
    }

    package func observe() -> ControlState {
        ControlState(
            chargingAllowed: state(allowed: .allowCharging, blocked: .stopCharging),
            adapterConnected: state(allowed: .connectAdapter, blocked: .cutAdapter))
    }

    /// Gives charging back to macOS and checks that it took. Safe to call at any time and more than once.
    @discardableResult
    package func restore() -> Bool {
        for _ in 0..<3 {
            run(.allowCharging)
            if hardware.adapter != nil { run(.connectAdapter) }
            if hardware.hasLED { run(.ledSystem) }
            let now = observe()
            if now.chargingAllowed == true, hardware.adapter == nil || now.adapterConnected == true { return true }
        }
        return false
    }

    private func state(allowed: ChargeCommand, blocked: ChargeCommand) -> Bool? {
        func holds(_ command: ChargeCommand) -> Bool {
            let writes = Self.writes(for: command, on: hardware)
            return !writes.isEmpty && writes.allSatisfy { smc.bytes($0.key) == $0.bytes }
        }
        return holds(allowed) ? true : holds(blocked) ? false : nil
    }

    private static func writes(for command: ChargeCommand, on hardware: ChargeHardware) -> [ChargeWrite] {
        switch (command, hardware.stop, hardware.adapter) {
        case (.allowCharging, .chte, _): [.allowCHTE]
        case (.stopCharging, .chte, _): [.stopCHTE]
        case (.allowCharging, .ch0bc, _): [.allowCH0B, .allowCH0C]
        case (.stopCharging, .ch0bc, _): [.stopCH0B, .stopCH0C]
        case (.connectAdapter, _, .chie): [.joinCHIE]
        case (.cutAdapter, _, .chie): [.cutCHIE]
        case (.connectAdapter, _, .ch0i): [.joinCH0I]
        case (.cutAdapter, _, .ch0i): [.cutCH0I]
        case (.connectAdapter, _, .ch0j): [.joinCH0J]
        case (.cutAdapter, _, .ch0j): [.cutCH0J]
        case (.connectAdapter, _, nil), (.cutAdapter, _, nil): []
        case (.ledSystem, _, _): hardware.hasLED ? [.ledSystem] : []
        case (.ledGreen, _, _): hardware.hasLED ? [.ledGreen] : []
        }
    }
}
