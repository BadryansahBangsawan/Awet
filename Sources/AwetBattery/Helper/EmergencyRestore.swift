import Foundation

/// `awet-helper --restore`: normal charging now, and nobody left who would stop it again.
package struct EmergencyRestore {
    package enum Result: Equatable, Sendable { case restored, helperStillRuns, notRestored }
    /// launchd kills a helper that does not leave after 15 s.
    private static let patience = 30

    private let isHelperRunning: () -> Bool
    private let stopHelper: () -> Void
    private let restore: () -> Bool
    private let wait: (TimeInterval) -> Void

    package init(
        isHelperRunning: @escaping () -> Bool, stopHelper: @escaping () -> Void, restore: @escaping () -> Bool,
        wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)
    ) {
        self.isHelperRunning = isHelperRunning
        self.stopHelper = stopHelper
        self.restore = restore
        self.wait = wait
    }

    /// A living helper would undo the restore within seconds, so it goes first.
    package func run() -> Result {
        if isHelperRunning() {
            stopHelper()
            for _ in 0..<Self.patience where isHelperRunning() { wait(1) }
            guard !isHelperRunning() else { return .helperStillRuns }
        }
        return restore() ? .restored : .notRestored
    }
}

/// Held by the one running helper. macOS lets go of it when the process ends, however it ends. Only root can open the
/// file, or any program could keep the helper from starting.
package final class HelperLock {
    package static let file = HelperStore.folder.appendingPathComponent("helper.lock")
    private let descriptor: Int32

    /// nil when another helper runs, or when the file cannot be made.
    package init?(file: URL = HelperLock.file) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        descriptor = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
    }

    deinit { close(descriptor) }

    package static func isHeld(_ file: URL = HelperLock.file) -> Bool {
        FileManager.default.fileExists(atPath: file.path) && HelperLock(file: file) == nil
    }
}
