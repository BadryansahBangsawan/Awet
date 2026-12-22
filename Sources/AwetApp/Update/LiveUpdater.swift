import AwetCore
import Foundation
import Observation
import Sparkle
import os

/// Updates through Sparkle. The feed, the public key and the daily schedule come from Info.plist,
/// which scripts/build-app.sh writes. Without them (swift run, a build with no update server) it does nothing.
@MainActor
@Observable
final class LiveUpdater: NSObject, UpdaterService {
    let currentVersion: String
    private(set) var availableVersion: String?
    private(set) var lastChecked: Date?
    var canCheck: Bool { controller != nil }
    @ObservationIgnored private let record = UpdateRecord(defaults: .standard)

    @ObservationIgnored private(set) var controller: SPUStandardUpdaterController?

    override init() {
        currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        super.init()
        guard Self.configured("SUFeedURL"), Self.configured("SUPublicEDKey") else { return }

        // Started by hand: a failing start must not put an alert in front of the user at launch.
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        let updater = controller.updater
        do {
            try updater.start()
        } catch {
            Logger(subsystem: "com.awet.app", category: "update")
                .error("updater did not start: \(error.localizedDescription, privacy: .public)")
            return
        }
        self.controller = controller
        lastChecked = record.checkedAt
        availableVersion = record.found(running: currentVersion)

        // Sparkle stays quiet until the next daily check, so ask once (without any window)
        // to bring the hint back after a relaunch.
        if let last = updater.lastUpdateCheckDate, updater.automaticallyChecksForUpdates,
           Date().timeIntervalSince(last) < updater.updateCheckInterval {
            updater.checkForUpdateInformation()
        }
    }

    /// The user asked: Sparkle shows its own window, including the error when the feed cannot be reached.
    func check() {
        controller?.checkForUpdates(nil)
    }

    private static func configured(_ key: String) -> Bool {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }
        return !value.isEmpty
    }
}

extension LiveUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        availableVersion = item.displayVersionString
        finished()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        availableVersion = nil
        finished()
    }

    private func finished() {
        let date = Date()
        record.finished(found: availableVersion, at: date)
        lastChecked = date
    }

    func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        if choice == .skip {
            availableVersion = nil
            record.skip()
        }
    }
}

extension LiveUpdater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A scheduled check may open Sparkle's window only when the app is already in front of the user.
    /// Otherwise the app shows its own hint from `availableVersion`, and `check()` opens the window.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }
}
