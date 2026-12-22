import Testing
import Foundation
@testable import AwetEngine

@MainActor
@Suite(.serialized) final class AppStatePreferencesTests {
    private let keys = [AppState.lastScanDateKey, AppState.confirmBeforeDeleteKey]
    private var saved: [String: Any] = [:]

    init() throws {
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    deinit {
        for key in keys {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    @Test func lastScanDateSurvivesRelaunch() {
        UserDefaults.standard.removeObject(forKey: AppState.lastScanDateKey)
        #expect((AppState.lastScanDateKey) == ("PureMac.LastScanDate"))
        #expect((AppState(performStartupTasks: false).lastScanDate) == nil)

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        AppState(performStartupTasks: false).lastScanDate = date

        #expect((AppState(performStartupTasks: false).lastScanDate) == (date))
    }

    @Test func confirmBeforeDeleteDefaultsOnAndFollowsTheSetting() {
        let state = AppState(performStartupTasks: false)
        #expect((AppState.confirmBeforeDeleteKey) == ("settings.general.confirmBeforeDelete"))
        #expect(state.confirmBeforeDelete)

        UserDefaults.standard.set(false, forKey: AppState.confirmBeforeDeleteKey)
        #expect(!(state.confirmBeforeDelete))

        UserDefaults.standard.set(true, forKey: AppState.confirmBeforeDeleteKey)
        #expect(state.confirmBeforeDelete)
    }
}
