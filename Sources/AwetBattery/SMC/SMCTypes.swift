import Foundation

/// How the firmware describes one key. Zero-size placeholders exist, so a name alone proves nothing.
package struct SMCKeyInfo: Equatable, Sendable {
    package var type: String
    package var size: Int
    package var attributes: UInt8

    package init(type: String, size: Int, attributes: UInt8) {
        self.type = type
        self.size = size
        self.attributes = attributes
    }

    package var isReadable: Bool { attributes & 0x80 != 0 }
    package var isWritable: Bool { attributes & 0x40 != 0 }
    /// Seen on this hardware: `B0AC` (0x84) is little-endian, `B0RM` (0x90) is big-endian.
    package var isLittleEndian: Bool { attributes & 0x04 != 0 }

    package func matches(types: Set<String>, size: Int) -> Bool {
        types.contains(type) && self.size == size && size > 0 && isReadable && isWritable
    }
}

/// Every write Awet can ever make. There is no way to write another key or another value.
package enum ChargeWrite: CaseIterable, Sendable {
    case stopCHTE, allowCHTE
    case stopCH0B, allowCH0B
    case stopCH0C, allowCH0C
    case cutCHIE, joinCHIE
    case cutCH0I, joinCH0I
    case cutCH0J, joinCH0J
    case ledSystem, ledGreen

    package var key: String {
        switch self {
        case .stopCHTE, .allowCHTE: "CHTE"
        case .stopCH0B, .allowCH0B: "CH0B"
        case .stopCH0C, .allowCH0C: "CH0C"
        case .cutCHIE, .joinCHIE: "CHIE"
        case .cutCH0I, .joinCH0I: "CH0I"
        case .cutCH0J, .joinCH0J: "CH0J"
        case .ledSystem, .ledGreen: "ACLC"
        }
    }

    package var bytes: [UInt8] {
        switch self {
        case .stopCHTE: [1, 0, 0, 0]
        case .allowCHTE: [0, 0, 0, 0]
        case .stopCH0B, .stopCH0C: [2]
        // CHIE accepts 1 and ignores it; only 8 cuts the adapter.
        case .cutCHIE: [8]
        case .cutCH0I, .cutCH0J: [1]
        case .ledGreen: [3]
        case .allowCH0B, .allowCH0C, .joinCHIE, .joinCH0I, .joinCH0J, .ledSystem: [0]
        }
    }
}

package protocol SMCReading: AnyObject {
    /// nil when the key does not exist or could not be asked for.
    func info(_ key: String) -> SMCKeyInfo?
    /// True only when the firmware itself said that it has no such key. A failed question is not an answer.
    func lacks(_ key: String) -> Bool
    func bytes(_ key: String) -> [UInt8]?
}

package protocol SMCAccess: SMCReading {
    /// False when the firmware refused.
    func perform(_ write: ChargeWrite) -> Bool
}

extension SMCReading {
    func float(_ key: String) -> Double? {
        guard let info = info(key), info.type == "flt ", let raw = bytes(key), raw.count == 4 else { return nil }
        let pattern = raw.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let value = Double(Float(bitPattern: pattern))
        return value.isFinite ? value : nil
    }

    func integer(_ key: String) -> Int? {
        guard let info = info(key), let raw = bytes(key), raw.count == info.size else { return nil }
        let ordered = info.isLittleEndian ? raw.reversed() : raw
        switch (info.type, info.size) {
        case ("si16", 2): return Int(Int16(bitPattern: UInt16(ordered[0]) << 8 | UInt16(ordered[1])))
        case ("ui16", 2): return Int(UInt16(ordered[0]) << 8 | UInt16(ordered[1]))
        case ("si8 ", 1): return Int(Int8(bitPattern: ordered[0]))
        case ("ui8 ", 1): return Int(ordered[0])
        default: return nil
        }
    }
}
