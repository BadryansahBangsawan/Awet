import Foundation
import IOKit

/// Talks to the real SMC. Reading needs no rights; `perform` needs root and takes only a `ChargeWrite`.
package final class AppleSMC: SMCAccess, @unchecked Sendable {
    // Byte offsets of the 80-byte structure the AppleSMC driver expects.
    private enum Offset { static let key = 0, size = 28, type = 32, attributes = 36, result = 40, command = 42, data = 48 }
    private enum Command: UInt8 { case read = 5, write = 6, info = 9 }
    private static let structSize = 80
    private static let keyNotFound: UInt8 = 0x84

    private let connection: io_connect_t
    private let lock = NSLock()
    private var known: [String: SMCKeyInfo] = [:]

    package init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == kIOReturnSuccess else { return nil }
        connection = opened
    }

    deinit { IOServiceClose(connection) }

    package func info(_ key: String) -> SMCKeyInfo? {
        lock.withLock { lookUp(key) }
    }

    package func lacks(_ key: String) -> Bool {
        lock.withLock { ask(.info, key: key, size: 0)?[Offset.result] == Self.keyNotFound }
    }

    package func bytes(_ key: String) -> [UInt8]? {
        lock.withLock {
            guard let info = lookUp(key), info.isReadable, info.size > 0, info.size <= 32,
                  let reply = call(.read, key: key, size: info.size) else { return nil }
            return Array(reply[Offset.data..<Offset.data + info.size])
        }
    }

    package func perform(_ write: ChargeWrite) -> Bool {
        lock.withLock {
            let payload = write.bytes
            guard let info = lookUp(write.key), info.isWritable, info.size == payload.count else { return false }
            return call(.write, key: write.key, size: info.size, payload: payload) != nil
        }
    }

    private func lookUp(_ key: String) -> SMCKeyInfo? {
        if let info = known[key] { return info }
        guard let reply = call(.info, key: key, size: 0) else { return nil }
        let type = String(decoding: reply[Offset.type..<Offset.type + 4].reversed(), as: UTF8.self)
        let info = SMCKeyInfo(type: type, size: Int(reply[Offset.size]), attributes: reply[Offset.attributes])
        known[key] = info
        return info
    }

    /// The reply of a request that worked.
    private func call(_ command: Command, key: String, size: Int, payload: [UInt8] = []) -> [UInt8]? {
        ask(command, key: key, size: size, payload: payload).flatMap { $0[Offset.result] == 0 ? $0 : nil }
    }

    /// Any reply of the firmware, a refusal included.
    private func ask(_ command: Command, key: String, size: Int, payload: [UInt8] = []) -> [UInt8]? {
        let name = Array(key.utf8)
        guard name.count == 4, payload.count <= 32 else { return nil }
        var request = [UInt8](repeating: 0, count: Self.structSize)
        // The driver reads the key as a native integer, so its characters sit in reverse order.
        request.replaceSubrange(Offset.key..<Offset.key + 4, with: name.reversed())
        request[Offset.size] = UInt8(size)
        request[Offset.command] = command.rawValue
        request.replaceSubrange(Offset.data..<Offset.data + payload.count, with: payload)
        var reply = [UInt8](repeating: 0, count: Self.structSize)
        var replySize = Self.structSize
        let status = IOConnectCallStructMethod(connection, 2, request, Self.structSize, &reply, &replySize)
        return status == kIOReturnSuccess ? reply : nil
    }
}
