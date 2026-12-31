import Foundation

/// Only one guard talks to the cooler. macOS frees the lock when its holder ends, however that happens.
struct GuardLock {
    let file: Int32

    /// nil when the folder cannot be used.
    init?(folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        file = Darwin.open(folder + "/cooler.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return nil }
    }

    /// Blocks until every guard before this one is gone.
    func wait() {
        while flock(file, LOCK_EX) != 0, errno == EINTR {}
    }

    /// False when a guard has it. Does not wait.
    func take() -> Bool { flock(file, LOCK_EX | LOCK_NB) == 0 }
    /// Closing alone leaves the lock with a program that is being started just now and still has a copy of the file.
    func release() {
        flock(file, LOCK_UN)
        close(file)
    }
}
