import Testing
import Foundation
@testable import AwetEngine

/// A clean that needs Full Disk Access shows the permission sheet, but
/// dismissing it must not erase the reason the clean failed.
@MainActor
@Suite(.serialized) final class CleanErrorFullDiskAccessTests {
    @Test func dismissingTheFullDiskAccessSheetKeepsTheCleanError() {
        let state = AppState(performStartupTasks: false)
        state.cleanError = "Couldn't remove 2 files."
        state.cleanErrorIsFDAFixable = true

        state.presentFullDiskAccessPromptForCleanError()
        state.dismissFullDiskAccessPromptForCleanError()

        #expect((state.cleanError) == ("Couldn't remove 2 files."))
        #expect(!(state.cleanErrorIsFDAFixable))
    }

    @Test func successfulRetryDoesNotBringBackTheOldError() async {
        let state = AppState(performStartupTasks: false)
        state.cleanError = "Old failure"
        state.cleanErrorIsFDAFixable = true
        state.presentFullDiskAccessPromptForCleanError()

        await state.retryAfterFullDiskAccess(items: [], context: .cleanup(failedCount: 1))
        state.dismissFullDiskAccessPromptForCleanError()

        #expect((state.cleanError) == nil)
        #expect(!(state.cleanErrorIsFDAFixable))
    }

    @Test func aNewerErrorWinsWhenTheSheetCloses() {
        let state = AppState(performStartupTasks: false)
        state.cleanError = "Old failure"
        state.cleanErrorIsFDAFixable = true
        state.presentFullDiskAccessPromptForCleanError()

        state.cleanError = "New failure"
        state.dismissFullDiskAccessPromptForCleanError()

        #expect((state.cleanError) == ("New failure"))
    }

    @Test func dismissingWithoutAnErrorInventsNothing() {
        let state = AppState(performStartupTasks: false)

        state.presentFullDiskAccessPromptForCleanError()
        state.dismissFullDiskAccessPromptForCleanError()

        #expect((state.cleanError) == nil)
        #expect(!(state.cleanErrorIsFDAFixable))
    }

}