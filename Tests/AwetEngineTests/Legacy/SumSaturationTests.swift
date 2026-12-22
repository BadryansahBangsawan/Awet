import Testing
import Foundation
@testable import AwetEngine

@MainActor
@Suite(.serialized) final class SumSaturationTests {
    @Test func displayedJunkTotalSaturatesInsteadOfTrapping() {
        let state = AppState(performStartupTasks: false)
        state.categoryResults[.systemJunk] = CategoryResult(
            category: .systemJunk,
            items: [],
            totalSize: .max
        )
        state.categoryResults[.userCache] = CategoryResult(
            category: .userCache,
            items: [],
            totalSize: 10
        )

        state.recomputeTotalJunkSize()

        #expect((state.totalJunkSize) == (.max), "An oversized scan must saturate, not crash the app")
    }
}
