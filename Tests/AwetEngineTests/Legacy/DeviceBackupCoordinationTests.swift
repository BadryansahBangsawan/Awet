import Testing
import Foundation
@testable import AwetEngine

@MainActor
@Suite(.serialized) final class DeviceBackupCoordinationTests {
    @Test func scheduledScanWaitsUntilBackupRemovalFinishes() {
        let state = AppState(performStartupTasks: false)
        #expect(state.canRunScheduledScan(isAppActive: false))

        state.deviceBackupRemovalInProgress = true
        #expect(!(state.canRunScheduledScan(isAppActive: false)))
        #expect(!(state.canRunScheduledScan(isAppActive: true)))

        state.deviceBackupRemovalInProgress = false
        #expect(state.canRunScheduledScan(isAppActive: false))
    }

    @Test func backupRemovalWaitsForActiveScanOrCleanup() {
        let state = AppState(performStartupTasks: false)
        #expect(state.canRemoveDeviceBackups)

        state.scanState = .scanning(progress: 0.5, currentCategory: "Mail Files")
        #expect(!(state.canRemoveDeviceBackups))
        state.scanState = .cleaning(progress: 0.5)
        #expect(!(state.canRemoveDeviceBackups))
        state.scanState = .completed
        #expect(state.canRemoveDeviceBackups)
        state.deviceBackupRemovalInProgress = true
        #expect(!(state.canRemoveDeviceBackups))
    }

    @Test func manualScansDoNotStartDuringBackupRemoval() {
        let state = AppState(performStartupTasks: false)
        state.deviceBackupRemovalInProgress = true
        state.startSmartScan()
        #expect((state.scanState) == (.idle))
        state.scanSingleCategory(.userCache)
        #expect((state.scanState) == (.idle))
    }

    @Test func manualAndScheduledCleanupWaitForBackupRemoval() {
        let state = AppState(performStartupTasks: false)
        let item = CleanableItem(name: "Fixture", path: "/fixtures/backup", size: 4096,
                                 category: .userCache, isSelected: true, lastModified: nil)
        state.categoryResults[.userCache] = CategoryResult(category: .userCache, items: [item], totalSize: item.size)
        state.scanState = .completed
        state.deviceBackupRemovalInProgress = true

        state.cleanAll()
        #expect((state.scanState) == (.completed))
        state.cleanAll(scheduled: true)
        #expect((state.scanState) == (.completed))
        state.cleanCategory(.userCache)
        #expect((state.scanState) == (.completed))
        #expect((state.categoryResults[.userCache]?.items.map(\.id)) == ([item.id]))
    }
}
