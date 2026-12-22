import AwetBattery
import Foundation

/// The running helper: one queue that decides, plus the things that wake it.
final class HelperDaemon {
    private let queue = DispatchQueue(label: "com.awet.helper.engine", qos: .userInitiated)
    private let core: HelperCore
    private let heartbeat: HeartbeatGuard
    private let timer: DispatchSourceTimer
    private let watch: DispatchSourceTimer
    private var stopSignals: [DispatchSourceSignal] = []
    private var notifications: BatteryNotifications?
    private var sleep: SleepWatcher?
    private var server: HelperServer?

    private let lock: HelperLock

    init() {
        guard let lock = HelperLock() else { Self.giveUp("another helper is running") }
        self.lock = lock
        let smc = AppleSMC()
        var controller: ChargeController?
        switch ChargeSupport.probe(smc) {
        case .supported(let hardware): controller = smc.map { ChargeController(smc: $0, hardware: hardware) }
        // A helper that went on now would leave an old stop in place for its whole life. launchd starts a new one.
        case .unsupported(.noSMC): Self.giveUp("the SMC does not answer")
        case .unsupported: break
        }
        core = HelperCore(
            source: BatteryReader(smc: smc), controller: controller, store: HelperStore(),
            history: HistoryStore(folder: HelperStore.folder.appendingPathComponent("history", isDirectory: true)),
            around: HelperSurroundings(
                conflicts: ConflictDetector.live, macOSWantsFull: { (MacOSChargePolicy.current() ?? 0) >= 100 },
                isLowPowerModeOn: { ProcessInfo.processInfo.isLowPowerModeEnabled }, setLowPowerMode: LowPowerSwitch.set,
                setKeepAwake: KeepAwake().set, scheduleWake: WakeSchedule.book, cancelWake: WakeSchedule.cancelAll,
                wokenByTimer: WakeSchedule.wasUsed, system: ProcessInfo.processInfo.operatingSystemVersionString))
        // The hung loop may hold the first SMC connection, so this restore opens its own. launchd starts a new helper.
        heartbeat = HeartbeatGuard {
            attempt(within: 5, restoreCharging) { _ in _exit(70) }
        }
        timer = DispatchSource.makeTimerSource(queue: queue)
        watch = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
    }

    /// The handlers hold the daemon on purpose: nothing else does while `dispatchMain` runs, and an optimised build
    /// may let go of it there. It would stay alive without a timer, and with charging stopped.
    func run() -> Never {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { self.leave() }
            source.resume()
            stopSignals.append(source)
        }
        sleep = SleepWatcher(
            queue: queue,
            willSleep: { self.beforeSleep() },
            didWake: { self.tick(.didWake) })
        if sleep == nil { Self.giveUp("macOS does not report sleep") }
        timer.setEventHandler { self.tick() }
        timer.schedule(deadline: .now())
        timer.resume()
        watch.setEventHandler { [heartbeat] in heartbeat.check() }
        watch.schedule(deadline: .now() + 5, repeating: 5)
        watch.resume()
        notifications = BatteryNotifications(queue: queue) { self.tick() }
        server = HelperServer(queue: queue, core: core) { self.schedule(1) }
        server?.start()
        dispatchMain()
    }

    private static func giveUp(_ reason: String) -> Never {
        FileHandle.standardError.write(Data("awet-helper: \(reason)\n".utf8))
        exit(75)
    }

    /// Restores charging and ends the process, also when the engine queue is stuck. Never with success: a helper that
    /// was only told to stop must come back, unless launchd itself removed it.
    private func leave() {
        queue.async { [core] in exit(core.shutDown() ? 75 : 1) }
        Thread.sleep(forTimeInterval: 5)
        attempt(within: 5, restoreCharging) { _exit($0 ? 75 : 1) }
    }

    private func tick(_ event: EngineEvent = .tick) {
        heartbeat.beat()
        // Rules follow the clock on the wall, also after a flight.
        NSTimeZone.resetSystemTimeZone()
        let pause = core.tick(event)
        // Awet was deleted. Success tells launchd not to start this helper again by itself.
        if core.shouldLeave { exit(core.shutDown() ? 0 : 1) }
        schedule(pause)
    }

    private func beforeSleep() {
        let pause = core.prepareForSleep { [heartbeat] seconds in
            heartbeat.beat()
            Thread.sleep(forTimeInterval: seconds)
        }
        schedule(pause)
    }

    private func schedule(_ seconds: TimeInterval) {
        heartbeat.beat()
        timer.schedule(deadline: .now() + seconds, leeway: .milliseconds(seconds > 2 ? 500 : 50))
    }
}
