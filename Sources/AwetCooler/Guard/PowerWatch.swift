import Foundation
import IOKit
import IOKit.pwr_mgt

/// Hears of sleep and holds it back until `allowSleep`. macOS waits 30 seconds at most.
final class PowerWatch {
    // iokit_common_msg(...) from IOMessage.h, which Swift cannot import.
    private static let canSleep: natural_t = 0xE000_0270
    private static let willSleepMessage: natural_t = 0xE000_0280
    private static let willNotSleep: natural_t = 0xE000_0290
    private static let hasPoweredOn: natural_t = 0xE000_0300

    private let onEvent: (GuardEvent) -> Void
    private var root: io_connect_t = 0
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var held: Int?

    /// nil when macOS does not take the registration.
    init?(queue: DispatchQueue, onEvent: @escaping (GuardEvent) -> Void) {
        self.onEvent = onEvent
        let context = Unmanaged.passUnretained(self).toOpaque()
        root = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue().receive(message, Int(bitPattern: argument))
        }, &notifier)
        guard root != 0 else { return nil }
        if let port { IONotificationPortSetDispatchQueue(port, queue) }
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if root != 0 { IOServiceClose(root) }
        if let port { IONotificationPortDestroy(port) }
    }

    func allowSleep() {
        guard let held else { return }
        self.held = nil
        IOAllowPowerChange(root, held)
    }

    private func receive(_ message: natural_t, _ argument: Int) {
        switch message {
        case Self.canSleep: IOAllowPowerChange(root, argument)
        case Self.willSleepMessage:
            held = argument
            onEvent(.willSleep)
        case Self.hasPoweredOn, Self.willNotSleep: onEvent(.didWake)
        default: break
        }
    }
}
