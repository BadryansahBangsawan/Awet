import Testing
import Foundation
@testable import AwetEngine

/// The Leftovers page must say whether it never looked, could not compare, or
/// found nothing. Before the first scan it claimed "No Orphaned Files", which
/// reads as "your Mac is clean" when nothing had been checked.
@MainActor
@Suite(.serialized) final class OrphanCopyTests {
    @Test func aPageThatHasNotScannedDiffersFromOneThatFoundNothing() async throws {
        let state = await MainActor.run {
            AppState(performStartupTasks: false, installedAppsProvider: { [] })
        }
        let freshCompleted = state.orphanScanCompleted
        #expect(!(freshCompleted), "A page that has not scanned must not show the clean-Mac state")

        state.findOrphans()
        for _ in 0..<200 {
            if state.orphanScanCompleted { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let completed = state.orphanScanCompleted
        let needsList = state.orphanScanNeedsAppList
        #expect(completed, "A refused scan still counts as finished, so the page stops saying \"not scanned\"")
        #expect(needsList, "The page must blame the missing app list, not claim a clean Mac")
    }

}
