import AppKit
import AwetCore
import Foundation
import Observation

@MainActor
protocol VitalsClock: AnyObject {
    func schedule(every seconds: TimeInterval, tick: @escaping @MainActor () -> Void) -> VitalsTimerHandle
}

protocol VitalsTimerHandle: AnyObject {
    func cancel()
}

@MainActor
final class RunLoopVitalsClock: VitalsClock {
    func schedule(every seconds: TimeInterval, tick: @escaping @MainActor () -> Void) -> VitalsTimerHandle {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in
            Task { @MainActor in tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return RunLoopTimerHandle(timer: timer)
    }
}

private final class RunLoopTimerHandle: VitalsTimerHandle {
    private let timer: Timer

    init(timer: Timer) {
        self.timer = timer
    }

    func cancel() {
        timer.invalidate()
    }
}

private final class VitalsToken: AnyObject {
    private var release: (() -> Void)?

    init(release: @escaping () -> Void) {
        self.release = release
    }

    deinit {
        release?()
    }
}

@MainActor
struct SystemDependencies {
    var probe: HardwareProbe
    var clock: any VitalsClock
    var readProcesses: () async -> [ProcessUse]
    var readLoginItems: () async -> [LoginItem]
    var setLoginItem: (URL, Bool) async -> LoginItemChange
    var readSnapshots: () async -> [String]?
    var deleteSnapshot: (String) async -> Bool
    var readProtection: () async -> [ProtectionCheck]
    var openURL: (URL) -> Void
    var openMail: () -> Void

    static func live() -> SystemDependencies {
        let sampler = ProcessSampler()
        let runner: CommandRunnerFn = { executable, arguments, timeout in
            await CommandRunner.run(executable, arguments, timeout: timeout)
        }
        let protection = ProtectionProbe.live(run: runner)
        return SystemDependencies(
            probe: .live,
            clock: RunLoopVitalsClock(),
            readProcesses: { await sampler.sample() },
            readLoginItems: { await MacLoginItems.shared.items() },
            setLoginItem: { await MacLoginItems.shared.set($1, app: $0) },
            readSnapshots: { await SnapshotsLive.list(run: runner) },
            deleteSnapshot: { await SnapshotsLive.delete($0, run: runner) },
            readProtection: { await protection.all() },
            openURL: { url in NSWorkspace.shared.open(url) },
            openMail: {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") else { return }
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
        )
    }
}

@MainActor
@Observable
public final class LiveSystemService: SystemService {
    public private(set) var vitals: SystemVitals?
    public private(set) var topProcesses: [ProcessUse] = []
    public private(set) var loginItems: [LoginItem] = []
    public private(set) var snapshotCount = 0
    public private(set) var protection: [ProtectionCheck] = []

    @ObservationIgnored private let dependencies: SystemDependencies
    @ObservationIgnored private var activeVitals = Set<UUID>()
    @ObservationIgnored private var timer: VitalsTimerHandle?
    @ObservationIgnored private var cpuBaseline: CPUCounters?
    @ObservationIgnored private var chip: ChipTemperature?
    @ObservationIgnored private var isReadingChip = false
    private let chipQueue = DispatchQueue(label: "com.awet.chip", qos: .utility)

    static let vitalsInterval: TimeInterval = 2

    public convenience init() {
        self.init(dependencies: .live())
    }

    init(dependencies: SystemDependencies) {
        self.dependencies = dependencies
    }

    public func startVitals() -> AnyObject {
        let id = UUID()
        activeVitals.insert(id)
        if activeVitals.count == 1 {
            beginVitals()
        }
        return VitalsToken { [weak self] in
            Task { @MainActor [weak self] in self?.endVitals(id) }
        }
    }

    private func beginVitals() {
        cpuBaseline = nil
        sampleVitals()
        timer = dependencies.clock.schedule(every: Self.vitalsInterval) { [weak self] in
            self?.sampleTimerTick()
        }
    }

    private func sampleTimerTick() {
        guard !activeVitals.isEmpty else { return }
        sampleVitals()
    }

    private func endVitals(_ id: UUID) {
        activeVitals.remove(id)
        guard activeVitals.isEmpty else { return }
        timer?.cancel()
        timer = nil
        cpuBaseline = nil
    }

    private func readChip() {
        guard !isReadingChip else { return }
        isReadingChip = true
        let read = dependencies.probe.chip
        chipQueue.async { [weak self] in
            let chip = read()
            Task { @MainActor [weak self] in self?.took(chip) }
        }
    }

    private func took(_ reading: ChipTemperature?) {
        isReadingChip = false
        chip = reading
        if !activeVitals.isEmpty { vitals?.chip = reading }
    }

    private func sampleVitals() {
        readChip()
        let counters = dependencies.probe.cpuCounters()
        var share = vitals?.cpu
        if let counters {
            share = CPUUsage.busyFraction(previous: cpuBaseline, current: counters) ?? share
            cpuBaseline = counters
        }
        // The first reading has nothing to compare with, and a made-up 0 would be read as a fact.
        guard let cpu = share else { return }
        let memory = dependencies.probe.memory()
        let gpu = dependencies.probe.gpu()
        let smc = dependencies.probe.smc()
        vitals = SystemVitals(
            cpu: cpu,
            gpu: gpu,
            memoryUsedBytes: memory.used,
            memoryTotalBytes: memory.total,
            temperatureC: smc.temperature,
            systemWatts: smc.watts,
            chip: chip
        )
    }

    public func refreshProcesses() async {
        topProcesses = await dependencies.readProcesses()
    }

    public func refreshLoginItems() async {
        loginItems = await dependencies.readLoginItems()
    }

    public func setLoginItem(_ id: String, enabled: Bool) async -> LoginItemChange {
        guard let item = loginItems.first(where: { $0.id == id }), item.canToggle, let url = item.url else { return .failed }
        let change = await dependencies.setLoginItem(url, enabled)
        // The list may have been read again meanwhile.
        if change == .done, let index = loginItems.firstIndex(where: { $0.id == id }) { loginItems[index].enabled = enabled }
        return change
    }

    public func refreshProtection() async {
        async let checks = dependencies.readProtection()
        async let snapshots = dependencies.readSnapshots()
        let checksValue = await checks
        let snapshotsValue = await snapshots
        protection = checksValue
        if let snapshotsValue {
            snapshotCount = snapshotsValue.count
        }
    }

    public func refreshSnapshots() async {
        if let found = await dependencies.readSnapshots() { snapshotCount = found.count }
    }

    public func fix(_ kind: ProtectionCheck.Kind) {
        dependencies.openURL(SystemSettingsDestination.fixURL(for: kind))
    }

    public func deleteSnapshots() async -> Bool {
        guard let snapshots = await dependencies.readSnapshots() else { return false }
        guard !snapshots.isEmpty else {
            snapshotCount = 0
            return true
        }
        var failures = 0
        for snapshot in snapshots {
            if !(await dependencies.deleteSnapshot(snapshot)) {
                failures += 1
            }
        }
        snapshotCount = failures
        return failures == 0
    }

    public func openAppleFeature(_ id: String) {
        if id == SystemSettingsDestination.mailFeatureID {
            dependencies.openMail()
            return
        }
        if let url = SystemSettingsDestination.featureURL(for: id) {
            dependencies.openURL(url)
        }
    }
}
