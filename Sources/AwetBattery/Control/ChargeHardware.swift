import Foundation

/// The controls this Mac's firmware really has, found by key, type and size. Never by macOS version: firmware is
/// shared by every system on the Mac and does not go back when macOS does.
package struct ChargeHardware: Equatable, Sendable {
    package enum Stop: String, Sendable { case chte = "CHTE", ch0bc = "CH0B+CH0C" }
    package enum Adapter: String, Sendable { case chie = "CHIE", ch0i = "CH0I", ch0j = "CH0J" }
    package var stop: Stop
    /// nil when the adapter cannot be cut here.
    package var adapter: Adapter?
    package var hasLED: Bool
}

package enum ChargeSupport: Equatable, Sendable {
    package enum Missing: String, Codable, Sendable {
        /// The firmware keeps a charge range itself (`bf**` keys). Awet does not write those.
        case firmwareRange
        case noControl
        /// The SMC did not answer, so nothing is known about its controls.
        case noSMC
    }
    case supported(ChargeHardware)
    case unsupported(Missing)

    package static func probe(_ smc: SMCReading?) -> ChargeSupport {
        guard let smc else { return .unsupported(.noSMC) }
        var isCertain = true
        func has(_ key: String, _ types: Set<String>, _ size: Int) -> Bool {
            if let info = smc.info(key) { return info.matches(types: types, size: size) }
            if !smc.lacks(key) { isCertain = false }
            return false
        }
        let byte: Set<String> = ["ui8 ", "hex_"]
        let stop: ChargeHardware.Stop
        if has("CHTE", ["ui32"], 4) {
            stop = .chte
        } else if has("CH0B", byte, 1), has("CH0C", byte, 1) {
            stop = .ch0bc
        } else {
            return .unsupported(!isCertain ? .noSMC : smc.info("bfF0") != nil ? .firmwareRange : .noControl)
        }
        let adapter: ChargeHardware.Adapter? =
            has("CHIE", byte, 1) ? .chie : has("CH0I", byte, 1) ? .ch0i : has("CH0J", byte, 1) ? .ch0j : nil
        // A key missed here would never be put back.
        guard isCertain else { return .unsupported(.noSMC) }
        return .supported(ChargeHardware(stop: stop, adapter: adapter, hasLED: has("ACLC", ["ui8 "], 1)))
    }
}
