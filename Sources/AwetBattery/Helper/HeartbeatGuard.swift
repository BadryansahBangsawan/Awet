import Foundation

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
