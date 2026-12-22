import AwetBattery
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Wakes booked with macOS under the helper's own name. Others' bookings are never touched.
enum WakeSchedule {
    private static let owner = HelperInfo.label as CFString

    static func book(_ date: Date) -> Bool {
        IOPMSchedulePowerEvent(date as CFDate, owner, kIOPMAutoWake as CFString) == kIOReturnSuccess
    }

    static func cancelAll() {
        let booked = IOPMCopyScheduledPowerEvents()?.takeRetainedValue() as? [[String: Any]] ?? []
        for event in booked where event[kIOPMPowerEventAppNameKey] as? String == HelperInfo.label {
            guard let date = event[kIOPMPowerEventTimeKey] as? Date else { continue }
            IOPMCancelScheduledPowerEvent(date as CFDate, owner, kIOPMAutoWake as CFString)
        }
    }

    /// The clock chip woke the Mac. On this hardware the reason then names "rtc".
    static func wasUsed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let reason = IORegistryEntryCreateCFProperty(root, "Wake Reason" as CFString, kCFAllocatorDefault, 0)
        return (reason?.takeRetainedValue() as? String)?.lowercased().contains("rtc") ?? false
    }
}
