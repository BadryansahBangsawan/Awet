import AwetCore
import Foundation
import IOKit

/// One look at the hardware.
package struct HardwareSample: Sendable, Equatable {
    package var reading: BatteryReading
    /// When the current was measured, on the uptime clock. macOS publishes it about every 35 s, so a value can
    /// be older than the command it is meant to judge.
    package var currentMeasuredAt: TimeInterval
    package var lidClosed: Bool
    /// False in a dark wake: the Mac runs for a moment and goes back to sleep without a warning.
    package var isFullyAwake: Bool
    package init(reading: BatteryReading, currentMeasuredAt: TimeInterval, lidClosed: Bool, isFullyAwake: Bool = true) {
        self.reading = reading
        self.currentMeasuredAt = currentMeasuredAt
        self.lidClosed = lidClosed
        self.isFullyAwake = isFullyAwake
    }
}

package protocol BatterySource: AnyObject {
    /// nil when the battery cannot be read or the values make no sense.
    func sample() -> HardwareSample?
}

package enum Uptime {
    /// Seconds since boot, sleep included, never set back by a clock change.
    package static var now: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
}

/// Reads AppleSmartBattery and the live SMC sensors. Needs no rights.
package final class BatteryReader: BatterySource {
    private let smc: SMCReading?

    package init(smc: SMCReading?) { self.smc = smc }

    package func sample() -> HardwareSample? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let registry: (String) -> Any? = {
            IORegistryEntryCreateCFProperty(service, $0 as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard var sample = Self.assemble(registry: registry, now: Date(), uptime: Uptime.now) else { return nil }
        Self.addPowerState(to: &sample)
        if let smc { Self.refine(&sample, with: smc) }
        return sample
    }

    static func assemble(registry: (String) -> Any?, now: Date, uptime: TimeInterval) -> HardwareSample? {
        func number(_ key: String) -> Int? { (registry(key) as? NSNumber)?.intValue }
        func flag(_ key: String) -> Bool { (registry(key) as? NSNumber)?.boolValue ?? false }
        guard let percent = number("CurrentCapacity"), let raw = number("AppleRawCurrentCapacity"),
              let full = number("AppleRawMaxCapacity"), let design = number("DesignCapacity"),
              let voltage = number("Voltage"), let current = number("InstantAmperage") ?? number("Amperage"),
              let temperature = number("Temperature"), full > 0, design > 0,
              (0...100).contains(percent), raw >= 0, raw <= full + full / 5
        else { return nil }
        let celsius = Double(temperature) / 100
        guard (-30...110).contains(celsius) else { return nil }
        let adapter = registry("AdapterDetails") as? [String: Any]
        let connected = flag("ExternalConnected")
        let age = number("UpdateTime").map { max(0, now.timeIntervalSince1970 - Double($0)) } ?? 0
        return HardwareSample(
            reading: BatteryReading(
                date: now, percent: percent, rawCurrentMAh: raw, rawMaxMAh: full,
                nominalMAh: number("NominalChargeCapacity") ?? full, designMAh: design, currentMA: current,
                voltageMV: voltage, isCharging: flag("IsCharging"), adapterConnected: connected,
                adapterRatedWatts: connected ? (adapter?["Watts"] as? NSNumber)?.intValue : nil,
                temperatureC: celsius, cycleCount: number("CycleCount") ?? 0),
            currentMeasuredAt: uptime - age, lidClosed: false)
    }

    /// Replaces the slow registry values with the SMC's live ones where they agree well enough to be the same thing.
    static func refine(_ sample: inout HardwareSample, with smc: SMCReading) {
        if let current = smc.integer("B0AC"), let voltage = smc.integer("B0AV"),
           abs(current) < 20_000, (5_000...20_000).contains(voltage) {
            sample.reading.currentMA = current
            sample.reading.voltageMV = voltage
            sample.currentMeasuredAt = Uptime.now
        }
        if let raw = smc.integer("B0RM"), raw > 0,
           abs(raw - sample.reading.rawCurrentMAh) <= sample.reading.rawMaxMAh / 12 {
            sample.reading.rawCurrentMAh = raw
        }
        // With the adapter cut by a key, macOS says "not connected" although the plug is in. AC-W still names the port.
        if let port = smc.integer("AC-W"), port > 0 { sample.reading.adapterConnected = true }
        sample.reading.adapterInputWatts = smc.float("PDTR").flatMap { (0...400).contains($0) ? $0 : nil }
        sample.reading.systemWatts = smc.float("PSTR").flatMap { (0...400).contains($0) ? $0 : nil }
    }

    private static func addPowerState(to sample: inout HardwareSample) {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return }
        defer { IOObjectRelease(root) }
        func number(_ key: String) -> NSNumber? {
            IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
        }
        sample.lidClosed = number("AppleClamshellState")?.boolValue ?? false
        // Bit 2 is graphics; a dark wake does not have it.
        sample.isFullyAwake = number("System Capabilities").map { $0.intValue & 2 != 0 } ?? true
    }
}

/// Calls back when macOS reports a battery change: plug, unplug, charging started or stopped.
package final class BatteryNotifications {
    private let port: IONotificationPortRef
    private var notification: io_object_t = 0
    private let handler: () -> Void

    package init?(queue: DispatchQueue, handler: @escaping () -> Void) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        self.port = port
        self.handler = handler
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        IONotificationPortSetDispatchQueue(port, queue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, { context, _, _, _ in
            guard let context else { return }
            Unmanaged<BatteryNotifications>.fromOpaque(context).takeUnretainedValue().handler()
        }, context, &notification)
        guard status == kIOReturnSuccess else { return nil }
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        IONotificationPortDestroy(port)
    }
}
