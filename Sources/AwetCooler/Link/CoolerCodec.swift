import AwetCore
import Foundation

/// Everything the guard can say to the cooler. There is deliberately no way to send other bytes: `05 06 00 00 00` upsets
/// the cooler.
enum CoolerCommand: Equatable, Sendable {
    case askReading
    /// 1...5
    case level(Int)
    case off
    /// False goes back to the level before.
    case fanOnly(Bool)
    case light(Bool)

    var bytes: Data {
        switch self {
        case .askReading: Data([0x05, 0x06, 0x20, 0x00, 0x00])
        case .level(let level): Data([0x06, 0x05, 0x00, 0x00, 0x04, UInt8(min(max(level, 1), 5))])
        case .off: Data([0x06, 0x05, 0x00, 0x00, 0xFB, 0x00])
        case .fanOnly(let isOn): Data([0x05, 0x07, 0x00, 0x00, isOn ? 0x01 : 0x00])
        case .light(let isOn): Data([0x05, 0x01, 0x00, 0x00, isOn ? 0x00 : 0x03])
        }
    }
}

extension CoolerReading {
    /// `8B 06 20 00 <plate> <hot side> <rpm lo> <rpm hi> <watts> 0F 01`. nil for every other message.
    init?(frame: Data, date: Date) {
        let bytes = [UInt8](frame)
        guard bytes.count == 11, bytes.starts(with: [0x8B, 0x06, 0x20, 0x00]) else { return nil }
        self.init(
            date: date, plateC: Int(Int8(bitPattern: bytes[4])), hotC: Int(Int8(bitPattern: bytes[5])),
            rpm: Int(bytes[6]) | Int(bytes[7]) << 8, watts: Int(bytes[8]))
    }
}

enum CoolerName {
    /// The only sign that is safe to search by: the maker's id also matches Xiaomi phones.
    static func isCooler(_ name: String?) -> Bool { name?.lowercased().contains("6max") ?? false }
}
