import AwetCooler
import AwetCore
import Foundation
import ServiceManagement

extension AwetRemoval {
    static func live(_ services: AppServices, stopWork: @escaping () -> Void) -> AwetRemoval {
        let files = FileManager.default
        let id = Bundle.main.bundleIdentifier ?? "com.awet.app"
        // The same two files as in Packaging/UNINSTALL.md.
        let helper = ["/Library/PrivilegedHelperTools/com.awet.helper", "/Library/LaunchDaemons/com.awet.helper.plist"]
        return AwetRemoval(
            helperIsInstalled: { helper.contains { files.fileExists(atPath: $0) } },
            removeHelper: {
                await services.battery.removeHelper()
                return services.battery.lastError
            },
            opensAtLogin: { SMAppService.mainApp.status == .enabled },
            removeLoginItem: { try SMAppService.mainApp.unregister() },
            stopCooler: {
                services.cooler.stopForRemoval()
                let lock = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Awet/cooler.lock")
                // With a link the guard needs at most 20 s to turn the cooler off and end.
                return await GuardEnd.wait(lock: lock, atMost: 25)
            },
            resumeCooler: { (services.cooler as? LiveCoolerService)?.start() },
            stopWork: stopWork,
            home: files.homeDirectoryForCurrentUser,
            app: Bundle.main.bundleURL,
            exists: { files.fileExists(atPath: $0.path) },
            delete: { try files.removeItem(at: $0) },
            trash: { try files.trashItem(at: $0, resultingItemURL: nil) },
            forgetSettings: {
                UserDefaults.standard.removePersistentDomain(forName: id)
                UserDefaults.standard.synchronize()
            },
            resetPermissions: {
                await Task.detached {
                    let tool = Process()
                    tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                    tool.arguments = ["reset", "All", id]
                    // A refusal leaves a row in System Settings and must not stop the removal.
                    guard (try? tool.run()) != nil else { return }
                    tool.waitUntilExit()
                }.value
            },
            // Not `terminate`: AppKit would save window state and the island its note into what was just removed.
            quit: { exit(0) })
    }
}

extension CoolerService {
    fileprivate func stopForRemoval() { (self as? LiveCoolerService)?.stop() }
}
