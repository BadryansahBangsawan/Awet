import AwetBattery
import Foundation

/// The emergency exit: stops the daemon, gives charging back to macOS and says whether the keys confirm it.
enum RestoreCommand {
    private static let service = "system/\(HelperInfo.label)"

    static func run() -> Int32 {
        let result = EmergencyRestore(
            isHelperRunning: { HelperLock.isHeld() || launchctl("print", service) },
            stopHelper: { _ = launchctl("bootout", service) },
            restore: restoreCharging
        ).run()
        switch result {
        case .restored:
            say("Charging is back to normal, checked in the SMC. The helper is stopped until this Mac restarts or Awet installs it again.")
            return 0
        case .helperStillRuns:
            say("NOT restored: the helper is still running and would stop the charge again. Restart this Mac, then run this again.")
            return 75
        case .notRestored:
            say("NOT restored: the SMC did not confirm normal charging. Run this again, or shut this Mac down and start it again.")
            return 1
        }
    }

    /// Fixed arguments only. True when launchctl ended with success.
    private static func launchctl(_ arguments: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}
