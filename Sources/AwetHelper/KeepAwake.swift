import Foundation
import IOKit.pwr_mgt

/// Holds off idle sleep while a charge has a limit to reach. The display may still sleep, and closing the lid still
/// puts the Mac to sleep. macOS drops the hold by itself when this process ends.
final class KeepAwake {
    private var assertion = IOPMAssertionID(kIOPMNullAssertionID)

    func set(_ on: Bool) {
        if assertion != IOPMAssertionID(kIOPMNullAssertionID) {
            IOPMAssertionRelease(assertion)
            assertion = IOPMAssertionID(kIOPMNullAssertionID)
        }
        guard on else { return }
        IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Awet is charging to the limit" as CFString, &assertion)
    }
}
