import Foundation
import IOKit
import IOKit.pwr_mgt

/// Tells the helper about sleep and holds the Mac back until charging is safe to leave alone.
final class SleepWatcher {
    // iokit_common_msg(...) from IOMessage.h, which Swift cannot import.
    private static let canSleep: natural_t = 0xE000_0270
    private static let willSleepMessage: natural_t = 0xE000_0280
    private static let willNotSleep: natural_t = 0xE000_0290
    private static let hasPoweredOn: natural_t = 0xE000_0300

    private let willSleep: () -> Void
    private let didWake: () -> Void
    private var root: io_connect_t = 0
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0

    /// nil when macOS does not take the registration: without it nobody hears of a sleep.
    init?(queue: DispatchQueue, willSleep: @escaping () -> Void, didWake: @escaping () -> Void) {
        self.willSleep = willSleep
        self.didWake = didWake
        let context = Unmanaged.passUnretained(self).toOpaque()
        root = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<SleepWatcher>.fromOpaque(context).takeUnretainedValue().receive(message, Int(bitPattern: argument))
        }, &notifier)
        guard root != 0 else { return nil }
        if let port { IONotificationPortSetDispatchQueue(port, queue) }
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if root != 0 { IOServiceClose(root) }
        if let port { IONotificationPortDestroy(port) }
    }

    private func receive(_ message: natural_t, _ argument: Int) {
        switch message {
        case Self.canSleep: IOAllowPowerChange(root, argument)
        case Self.willSleepMessage:
            willSleep()
            IOAllowPowerChange(root, argument)
        case Self.hasPoweredOn, Self.willNotSleep: didWake()
        default: break
        }
    }
}
