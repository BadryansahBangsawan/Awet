import Testing
import Foundation

@testable import AwetEngine

/// The rail's schedule card said "Scheduled cleanup" next to a switch that, by
/// default, only scans — Settings calls it "Enable scheduled scanning" and
/// auto-clean is off. The card now names what the schedule will actually do.
@Suite(.serialized) final class ScheduledCopyTests {
    @Test func theCardNamesWhatTheScheduleDoes() {
        var scanning = ScheduleConfig()
        scanning.isEnabled = true
        #expect((scanning.railTitleKey) == ("Scheduled scan"), "A schedule that only scans must not promise a cleanup")

        var cleaning = scanning
        cleaning.autoClean = true
        #expect((cleaning.railTitleKey) == ("Scheduled cleanup"))
    }

    @Test func autoPurgeAloneStillOnlyScans() {
        var config = ScheduleConfig()
        config.isEnabled = true
        config.autoPurge = true
        #expect((config.railTitleKey) == ("Scheduled scan"), "Purging after a scan does not clean the whole Mac")
    }

}
