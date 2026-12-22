import Foundation
import Testing
@testable import AwetEngine

/// Settings > Schedule describes what an unattended clean does. It moves the
/// selection to the Trash, so the copy must say so and must not promise a
/// permanent delete.
@MainActor
@Suite(.serialized) final class ScheduleCopyTests {
    @Test func scheduledNotificationAboveThresholdIsUnchanged() {
        let body = AppState.scheduledNotificationBody(
            found: 10_000,
            selectedSize: 10_000,
            autoClean: true,
            minimumCleanSize: 5_000
        )

        #expect(body.contains("Found"), "\((body))")
        #expect(!(body.localizedCaseInsensitiveContains("nothing was removed")), "\((body))")
    }

    @Test func suppressedScheduledCleanNotificationSaysNothingWasRemoved() {
        let body = AppState.scheduledNotificationBody(
            found: 10_000,
            selectedSize: 100,
            autoClean: true,
            minimumCleanSize: 5_000
        )

        #expect(body.localizedCaseInsensitiveContains("nothing was removed"), "a clean suppressed by the minimum size must say so, got: \(body)")
        #expect(!(body.localizedCaseInsensitiveContains("cleaned")), "\((body))")
    }

}
