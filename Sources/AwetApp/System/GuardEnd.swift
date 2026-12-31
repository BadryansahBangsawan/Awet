import AwetCooler
import Foundation

/// The guard holds a `flock` on its lock file for as long as it lives, and macOS frees it however it ends. So the lock
/// can be taken exactly when the guard is gone.
enum GuardEnd {
    private static let pause: TimeInterval = 0.1

    /// False when the guard still holds the lock after `atMost` seconds, or gave up and left the cooler on. Waits on a queue of its own.
    static func wait(lock: URL, atMost: TimeInterval) async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let file = open(lock.path, O_RDWR | O_CLOEXEC)
                // No file: no guard ever ran.
                guard file >= 0 else { return done.resume(returning: true) }
                defer { close(file) }
                let end = Date().addingTimeInterval(atMost)
                while flock(file, LOCK_EX | LOCK_NB) != 0 {
                    if Date() >= end { return done.resume(returning: false) }
                    Thread.sleep(forTimeInterval: pause)
                }
                flock(file, LOCK_UN)
                done.resume(returning: !GuardMark(folder: lock.deletingLastPathComponent()).isSet)
            }
        }
    }
}
