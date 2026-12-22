import Foundation

/// Runs `work` for at most `seconds`, then `leave` in any case. For work on hardware that may never answer.
package func attempt(within seconds: TimeInterval, _ work: @escaping @Sendable () -> Bool, then leave: (Bool) -> Void) {
    let done = DispatchSemaphore(value: 0)
    let result = Outcome()
    // A thread of its own: the shared pool may be full of stuck work.
    Thread.detachNewThread {
        result.value = work()
        done.signal()
    }
    leave(done.wait(timeout: .now() + seconds) == .success && result.value)
}

/// Read only after the semaphore said that it was written.
private final class Outcome: @unchecked Sendable { var value = false }

/// Watches the helper's loop from another thread. A loop that hangs would leave a stop in place for ever.
package final class HeartbeatGuard: @unchecked Sendable {
    private let limit: TimeInterval
    private let clock: () -> TimeInterval
    private let onHang: () -> Void
    private let lock = NSLock()
    private var lastBeat: TimeInterval
    private var fired = false

    /// The default clock stands still while the Mac sleeps, so a night is not taken for a hang.
    package init(
        limit: TimeInterval = 60, clock: @escaping () -> TimeInterval = { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 },
        onHang: @escaping () -> Void
    ) {
        self.limit = limit
        self.clock = clock
        self.onHang = onHang
        lastBeat = clock()
    }

    package func beat() { lock.withLock { lastBeat = clock() } }

    package func check() {
        let hangs = lock.withLock {
            guard !fired, clock() - lastBeat > limit else { return false }
            fired = true
            return true
        }
        if hangs { onHang() }
    }
}
