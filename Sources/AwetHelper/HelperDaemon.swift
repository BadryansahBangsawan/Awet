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

    init() {
        let smc = AppleSMC()
        var controller: ChargeController?
        if let smc, case .supported(let hardware) = ChargeSupport.probe(smc) {
            controller = ChargeController(smc: smc, hardware: hardware)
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
            _ = restoreCharging()
            _exit(70)
        }
        timer = DispatchSource.makeTimerSource(queue: queue)
        watch = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
    }

    func run() -> Never {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { [weak self] in self?.leave() }
            source.resume()
            stopSignals.append(source)
        }
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.schedule(deadline: .now())
        timer.resume()
        watch.setEventHandler { [heartbeat] in heartbeat.check() }
        watch.schedule(deadline: .now() + 5, repeating: 5)
        watch.resume()
        notifications = BatteryNotifications(queue: queue) { [weak self] in self?.tick() }
        sleep = SleepWatcher(
            queue: queue,
            willSleep: { [weak self] in self?.beforeSleep() },
            didWake: { [weak self] in self?.tick(.didWake) })
        server = HelperServer(queue: queue, core: core) { [weak self] in self?.schedule(1) }
        server?.start()
        dispatchMain()
    }

    /// Restores charging and ends the process, also when the engine queue is stuck.
    private func leave() {
        queue.async { [core] in exit(core.shutDown() ? 0 : 1) }
        Thread.sleep(forTimeInterval: 5)
        _exit(restoreCharging() ? 0 : 1)
    }

    private func tick(_ event: EngineEvent = .tick) {
        heartbeat.beat()
        schedule(core.tick(event))
    }

    private func beforeSleep() {
        core.prepareForSleep { [heartbeat] seconds in
            heartbeat.beat()
            Thread.sleep(forTimeInterval: seconds)
        }
        heartbeat.beat()
    }

    private func schedule(_ seconds: TimeInterval) {
        heartbeat.beat()
        timer.schedule(deadline: .now() + seconds, leeway: .milliseconds(seconds > 2 ? 500 : 50))
    }
}
