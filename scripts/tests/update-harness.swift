// Test stand-in for the app's executable, compiled together with the real LiveUpdater (see update-e2e.sh).
//   probe     ask LiveUpdater what the feed offers, without any window
//   install   run one real Sparkle update, answering "install" to every question
import AppKit
import AwetCore
import Sparkle

private func say(_ line: String) {
    FileHandle.standardOutput.write(Data("harness: \(line)\n".utf8))
}

private final class AutoDriver: NSObject, SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        say("found \(item.displayVersionString)")
        reply(.install)
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        say("nothing found")
        exit(2)
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let error = error as NSError
        let reason = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription ?? ""
        say("error \(error.code): \(error.localizedDescription) \(reason)")
        exit(1)
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        say("verified and ready")
        reply(.install)
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        say("installing")
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() {}
}

/// The installed update is the real Awet. Opened, it would run with real services and write into this user's Library.
private final class StaysClosed: NSObject, SPUUpdaterDelegate {
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { false }
}

@main
enum Harness {
    @MainActor
    static func main() {
        let mode = CommandLine.arguments.dropFirst().first ?? "probe"
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)

        let driver = AutoDriver(), delegate = StaysClosed()
        var installer: SPUUpdater?
        if mode == "install" {
            let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: delegate)
            do { try updater.start() } catch { say("start failed: \(error.localizedDescription)"); exit(1) }
            updater.checkForUpdates()
            installer = updater
        } else {
            Task { @MainActor in
                let service = LiveUpdater()
                guard let updater = service.controller?.updater else { say("not configured"); exit(1) }
                while updater.sessionInProgress { try? await Task.sleep(for: .milliseconds(100)) }
                updater.checkForUpdateInformation()
                repeat { try? await Task.sleep(for: .milliseconds(200)) } while updater.sessionInProgress
                say("current=\(service.currentVersion) available=\(service.availableVersion ?? "nil") "
                    + "lastChecked=\(service.lastChecked == nil ? "nil" : "set")")
                exit(0)
            }
        }
        Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { _ in say("timeout"); exit(3) }
        withExtendedLifetime((driver, delegate, installer)) { application.run() }
    }
}
