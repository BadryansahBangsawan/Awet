import Foundation
import IOKit

struct SMCValue: Equatable, Sendable {
    var type: UInt32
    var bytes: [UInt8]
}

enum SMCEncoding {
    static func fourCC(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// `flt ` is a little-endian float on Apple silicon; `sp78` is big-endian 8.8 on Intel.
    static func decode(_ value: SMCValue) -> Double? {
        if value.type == fourCC("flt "), value.bytes.count == 4 {
            let bits = UInt32(value.bytes[0])
                | (UInt32(value.bytes[1]) << 8)
                | (UInt32(value.bytes[2]) << 16)
                | (UInt32(value.bytes[3]) << 24)
            let number = Double(Float(bitPattern: bits))
            return number.isFinite ? number : nil
        }
        if value.type == fourCC("sp78"), value.bytes.count >= 2 {
            let raw = Int16(bitPattern: (UInt16(value.bytes[0]) << 8) | UInt16(value.bytes[1]))
            return Double(raw) / 256
        }
        return nil
    }

    static func temperature(_ value: SMCValue) -> Double? {
        guard let celsius = decode(value), (-40...150).contains(celsius) else { return nil }
        return celsius
    }

    static func watts(_ value: SMCValue) -> Double? {
        guard let power = decode(value), power.isFinite, (-1000...1000).contains(power) else { return nil }
        return power
    }
}

enum SMCHardware {
    static let temperatureKeys = [
        "TB0T",
        "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0f", "Tp0j",
        "Tp0T", "Tp1T", "Tp2T", "Tp3T", "Tp4T", "Tp5T", "Tp6T", "Tp7T", "Tp8T", "Tp9T"
    ]

    static func read() -> (temperature: Double?, watts: Double?) {
        guard let smc = AppleSMC() else { return (nil, nil) }
        return (temperature(read: smc.read), watts(read: smc.read))
    }

    static func temperature(read: (String) -> SMCValue?) -> Double? {
        for key in temperatureKeys {
            if let value = read(key), let celsius = SMCEncoding.temperature(value) { return celsius }
        }
        return nil
    }

    static func watts(read: (String) -> SMCValue?) -> Double? {
        guard let value = read("PSTR") else { return nil }
        return SMCEncoding.watts(value)
    }
}

/// Read-only AppleSMC client. Never calls the write command.
final class AppleSMC {
    private static let totalSize = 80
    private static let keyOffset = 0
    private static let dataSizeOffset = 28
    private static let dataTypeOffset = 32
    private static let resultOffset = 40
    private static let commandOffset = 42
    private static let indexOffset = 44
    private static let bytesOffset = 48

    /// The commands Awet sends, all of them reads. Numbers as in `smc.h` of smcFanControl; 6 writes and is not here.
    enum Command: UInt8, CaseIterable {
        case readKey = 5
        case keyAtIndex = 8
        case keyInfo = 9
    }

    private let connection: io_connect_t
    /// Size and type of a key never change, and asking for them again would double the cost of every read.
    private var infos: [UInt32: (size: UInt32, type: UInt32)] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS else { return nil }
        connection = opened
    }

    deinit {
        IOServiceClose(connection)
    }

    func read(_ key: String) -> SMCValue? {
        let code = SMCEncoding.fourCC(key)
        if infos[code] == nil, let info = call(key: code, command: .keyInfo, dataSize: 0),
           let size = info.dataSize, let type = info.dataType, (1...32).contains(size) {
            infos[code] = (size, type)
        }
        guard let (size, type) = infos[code] else { return nil }
        guard let output = call(key: code, command: .readKey, dataSize: size)
        else { return nil }
        let end = Self.bytesOffset + Int(size)
        guard output.buffer.count >= end else { return nil }
        return SMCValue(type: type, bytes: Array(output.buffer[Self.bytesOffset..<end]))
    }

    /// The name of the key at a place in the SMC's list, which holds `#KEY` of them.
    func key(at index: Int) -> String? {
        guard let output = exchange(Self.request(key: 0, command: .keyAtIndex, dataSize: 0, index: UInt32(index))) else { return nil }
        let code = Self.read(output, at: Self.keyOffset)
        return String(bytes: (0..<4).map { UInt8(truncatingIfNeeded: code >> (8 * (3 - $0))) }, encoding: .ascii)
    }

    private struct Reply {
        var dataSize: UInt32?
        var dataType: UInt32?
        var buffer: [UInt8]
    }

    static func request(key: UInt32, command: Command, dataSize: UInt32, index: UInt32 = 0) -> [UInt8] {
        var input = [UInt8](repeating: 0, count: totalSize)
        write(key, into: &input, at: keyOffset)
        write(dataSize, into: &input, at: dataSizeOffset)
        write(index, into: &input, at: indexOffset)
        input[commandOffset] = command.rawValue
        return input
    }

    private func call(key: UInt32, command: Command, dataSize: UInt32) -> Reply? {
        guard let output = exchange(Self.request(key: key, command: command, dataSize: dataSize)) else { return nil }
        let size = Self.read(output, at: Self.dataSizeOffset)
        let type = Self.read(output, at: Self.dataTypeOffset)
        return Reply(dataSize: size, dataType: type, buffer: output)
    }

    private func exchange(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Self.totalSize)
        var outputSize = Self.totalSize
        let result = input.withUnsafeBytes { inputBytes in
            output.withUnsafeMutableBytes { outputBytes in
                IOConnectCallStructMethod(
                    connection, 2, inputBytes.baseAddress, Self.totalSize,
                    outputBytes.baseAddress, &outputSize
                )
            }
        }
        guard result == KERN_SUCCESS, outputSize == Self.totalSize, output[Self.resultOffset] == 0 else { return nil }
        return output
    }

    private static func write(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
        for index in 0..<4 {
            buffer[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * index))
        }
    }

    private static func read(_ buffer: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | (UInt32(buffer[offset + $1]) << (8 * $1)) }
    }
}
