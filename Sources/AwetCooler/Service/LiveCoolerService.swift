import AppKit
import AwetCore
import Foundation
import Observation

/// Decides what the cooler should do, tells the guard, and shows what the guard says is true.
@MainActor @Observable
public final class LiveCoolerService: CoolerService {
    public private(set) var link: CoolerLink = .idle
    public private(set) var isKnown = false
    public private(set) var mode: CoolerMode = .automatic
    public private(set) var chip: ChipTemperature?
    /// Replaced when a value changed; its date is that of the change.
    public private(set) var reading: CoolerReading?
    public private(set) var output: CoolerOutput = .off
    public private(set) var holds: [CoolerHold] = []
    public private(set) var air: CoolerAir = .careful
    public private(set) var outsideDewPointC: Double?
    public private(set) var currentPlace: CoolerPlace?
    public private(set) var places: [CoolerPlace] = []
    public private(set) var hasLocationPermission = false
    public private(set) var rules = CoolerRules()
    public private(set) var history: [CoolerSample] = []

    /// Told once per episode, and the same kind not again within half an hour.
    @ObservationIgnored public var onNotice: ((CoolerNotice) -> Void)?

    static let sampleEvery: TimeInterval = 10
    static let remembered: TimeInterval = 3600
    /// Weightiest first.
    private static let weight: [CoolerHold] = [
        .tooHot, .dew, .noEffect, .chipUnreadable, .weakAdapter, .onBattery, .night, .drying,
    ]

    @ObservationIgnored private let power: @MainActor () -> CoolerPower
    @ObservationIgnored private let thermometer: any ChipThermometer
    @ObservationIgnored private let airKeeper: any AirKeeping
    @ObservationIgnored private let surroundings: any CoolerSurroundings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keeper: GuardProcess

    @ObservationIgnored private var cooler: UUID?
    @ObservationIgnored private var ladder = Ladder()
    @ObservationIgnored private var adapter = AdapterCheck()
    @ObservationIgnored private var gate = NoticeGate()
    @ObservationIgnored private var guardHolds: [CoolerHold] = []
    /// The answer to a search stays on the screen after the guard has gone.
    @ObservationIgnored private var answer: CoolerLink?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isTicking = false
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var sleep = Sleep.awake
    @ObservationIgnored private var lastSample: TimeInterval?

    private enum Sleep { case awake, asleep, wakingInTheDark }

    /// `program` is the guard, `folder` holds its lock file.
    public convenience init(
        program: URL, folder: URL, chip: any ChipThermometer, power: @escaping @MainActor () -> CoolerPower,
        defaults: UserDefaults = .standard
    ) {
        self.init(
            chip: chip, air: AirWatch(defaults: defaults), surroundings: MacSurroundings(), power: power, defaults: defaults,
            launch: { GuardProgram(program: program, folder: folder, onReport: $0, onEnd: $1) })
    }

    init(
        chip: any ChipThermometer, air: any AirKeeping, surroundings: any CoolerSurroundings,
        power: @escaping @MainActor () -> CoolerPower, defaults: UserDefaults, launch: @escaping GuardProcess.Launch
    ) {
        thermometer = chip
        airKeeper = air
        self.surroundings = surroundings
        self.power = power
        self.defaults = defaults
        keeper = GuardProcess(moment: { surroundings.moment }, launch: launch)
        let stored = Stored(defaults)
        (cooler, isKnown, mode, rules) = (stored.cooler, stored.cooler != nil, stored.mode, stored.rules)
        readAir()
        keeper.onReport = { [weak self] in self?.hear($0) }
        keeper.onLoss = { [weak self] in self?.lostGuard() }
        airKeeper.onChange = { [weak self] in
            self?.readAir()
            self?.step()
        }
        surroundings.onSleep = { [weak self] in self?.fallAsleep() }
        surroundings.onWake = { [weak self] in self?.wake() }
    }

    public func start() {
        isStarted = true
        step()
    }

    /// Does not wait: the guard turns the cooler off by itself.
    public func stop() {
        isStarted = false
        keeper.stop()
        showNoGuard()
        followTicking()
    }

    // MARK: what the screens ask

    public func watch() -> AnyObject {
        watchers += 1
        followTicking()
        return CoolerWatch { [weak self] in
            self?.watchers -= 1
            self?.followTicking()
        }
    }

    public func search() {
        guard isStarted else { return }
        answer = nil
        set(\.link, .searching)
        keeper.lookAround(order(decide().output))
        step()
    }

    public func setMode(_ mode: CoolerMode) {
        set(\.mode, mode)
        defaults.set(mode.rawValue, forKey: Stored.modeKey)
        answer = nil
        if mode == .off {
            keeper.forgetFailure()
            if !keeper.isRunning { set(\.link, .idle) }
        }
        step()
    }

    public func setRules(_ rules: CoolerRules) {
        guard rules.isValid, let data = try? JSONEncoder().encode(rules) else { return }
        set(\.rules, rules)
        defaults.set(data, forKey: Stored.rulesKey)
        step()
    }

    public func setAir(_ air: CoolerPlace.Air?, wifi: String?) { airKeeper.setAir(air, wifi: wifi) }
    public func requestLocationPermission() { airKeeper.requestLocationPermission() }

    public func openBluetoothSettings() {
        let page = link == .noPermission ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        if let url = URL(string: "x-apple.systempreferences:\(page)") { NSWorkspace.shared.open(url) }
    }

    // MARK: deciding

    private func decide() -> Ladder.Decision {
        let now = surroundings.moment, power = power()
        let time = Calendar.current.dateComponents([.hour, .minute], from: surroundings.date)
        return ladder.decide(now, .init(
            mode: mode, rules: rules, batteryC: power.batteryC, hasCharger: power.hasCharger,
            minute: (time.hour ?? 0) * 60 + (time.minute ?? 0), isCooling: isCooling, adapterCap: adapter.cap(at: now)))
    }

    private var isCooling: Bool {
        if link == .connected, case .level = output { return true }
        return false
    }

    /// Looks at everything again and tells the guard what is new.
    private func step() {
        defer { followTicking() }
        guard isStarted, sleep == .awake else { return }
        let decision = decide()
        let isWanted = keeper.isSearching || isKnown && (mode != .off || decision.output != .off)
        if isWanted { keeper.want(order(decision.output)) } else { keeper.letGo() }
        let all = keeper.isRunning ? Set(guardHolds + decision.holds) : []
        set(\.holds, Self.weight.filter(all.contains))
        airKeeper.isNeeded = link == .connected && mode != .off
        tellNews()
    }

    private func order(_ output: CoolerOutput) -> GuardOrder {
        let lowest = airKeeper.air.lowestPlateC
        return GuardOrder(
            number: 0, output: output, lowestPlateC: lowest.isFinite ? lowest : nil, light: rules.light, cooler: cooler)
    }

    private func tellNews() {
        var news = Set<CoolerNotice>()
        if link == .guardFailed { news.insert(.guardFailed) }
        if link == .connected {
            for hold in holds {
                switch hold {
                case .dew: news.insert(.dew)
                case .weakAdapter: news.insert(.weakAdapter)
                case .chipUnreadable: news.insert(.chipUnreadable)
                case .noEffect: news.insert(.noEffect)
                case .outOfReach, .tooHot, .onBattery, .night, .drying: break
                }
            }
        }
        for notice in gate.fresh(news, at: surroundings.moment) { onNotice?(notice) }
    }

    // MARK: the guard

    private func hear(_ report: GuardReport) {
        if keeper.isLettingGo || !keeper.isRunning {
            set(\.link, answer ?? report.link)
        } else {
            answer = [.notFound, .noPermission, .bluetoothOff].contains(report.link) ? report.link : nil
            set(\.link, report.link)
        }
        let isConnected = report.link == .connected
        if isConnected, let found = report.cooler, found != cooler {
            cooler = found
            defaults.set(found.uuidString, forKey: Stored.coolerKey)
            set(\.isKnown, true)
        }
        showReading(isConnected ? report.reading : nil)
        set(\.output, report.output)
        guardHolds = report.holds
        if isConnected, report.holds.isEmpty, let watts = report.reading?.watts {
            adapter.look(report.output, watts: watts, at: surroundings.moment)
        } else {
            adapter.forget()
        }
        step()
    }

    private func lostGuard() {
        adapter.forget()
        guardHolds = []
        showReading(nil)
        if keeper.hasFailed {
            set(\.output, .off)
            set(\.link, .guardFailed)
        } else if link == .connected {
            set(\.link, .reconnecting)
        }
        step()
    }

    private func showNoGuard() {
        adapter.forget()
        guardHolds = []
        showReading(nil)
        set(\.output, .off)
        set(\.holds, [])
        set(\.link, answer ?? .idle)
        airKeeper.isNeeded = false
    }

    // MARK: sleep

    private func fallAsleep() {
        sleep = .asleep
        // Nothing dries in sleep, and what was hot before says nothing afterwards.
        ladder = Ladder()
        adapter.forget()
        keeper.pause()
        set(\.output, .off)
        showReading(nil)
        followTicking()
    }

    private func wake() {
        guard sleep != .awake else { return }
        if keeper.isRunning, surroundings.isAwakeInTheDark {
            sleep = .wakingInTheDark
            followTicking()
        } else {
            sleep = .awake
            keeper.resume()
            step()
        }
    }

    // MARK: every second

    /// Only while someone watches or the guard runs.
    private func followTicking() {
        let isNeeded = sleep != .asleep && (watchers > 0 || keeper.isRunning)
        guard isNeeded != isTicking else { return }
        isTicking = isNeeded
        if isNeeded {
            surroundings.startTicking { [weak self] in self?.tick() }
            readChip()
        } else {
            surroundings.stopTicking()
            set(\.chip, nil)
        }
    }

    private func tick() {
        if sleep == .wakingInTheDark { wake() }
        guard sleep == .awake else { return }
        readChip()
        let wasRunning = keeper.isRunning
        keeper.tick()
        // It never said that it let go, and its pipe was closed.
        if wasRunning, !keeper.isRunning, !keeper.hasFailed { showNoGuard() }
        step()
        remember()
    }

    private func readChip() {
        guard !isReading, sleep == .awake else { return }
        isReading = true
        surroundings.read(thermometer) { [weak self] in self?.learn($0) }
    }

    private func learn(_ temperature: ChipTemperature?) {
        isReading = false
        guard isTicking, sleep == .awake else { return }
        set(\.chip, temperature)
        if let hottest = temperature?.hottestC { ladder.read(hottest, at: surroundings.moment) }
        step()
    }

    private func remember() {
        let now = surroundings.moment
        guard chip != nil || reading != nil, now - (lastSample ?? -.infinity) >= Self.sampleEvery else { return }
        lastSample = now
        let date = surroundings.date
        history = history.filter { date.timeIntervalSince($0.date) <= Self.remembered }
            + [CoolerSample(date: date, chipC: chip?.hottestC, plateC: reading?.plateC)]
    }

    // MARK: showing

    private func readAir() {
        set(\.air, airKeeper.air)
        set(\.outsideDewPointC, airKeeper.outsideDewPointC)
        set(\.currentPlace, airKeeper.currentPlace)
        set(\.places, airKeeper.places)
        set(\.hasLocationPermission, airKeeper.hasLocationPermission)
    }

    private func showReading(_ new: CoolerReading?) {
        guard var same = new, let reading else { return set(\.reading, new) }
        same.date = reading.date
        if same != reading { self.reading = new }
    }

    /// Not every compiler leaves out the redraw for an equal value.
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<LiveCoolerService, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

private final class CoolerWatch: Sendable {
    private let release: @MainActor @Sendable () -> Void
    init(_ release: @escaping @MainActor @Sendable () -> Void) { self.release = release }
    // Later, not now: a page may be let go of in the middle of drawing.
    deinit { DispatchQueue.main.async { [release] in MainActor.assumeIsolated { release() } } }
}

private struct Stored {
    static let coolerKey = "cooler.id", modeKey = "cooler.mode", rulesKey = "cooler.rules"

    var cooler: UUID?
    var mode = CoolerMode.automatic
    var rules = CoolerRules()

    init(_ defaults: UserDefaults) {
        cooler = (defaults.object(forKey: Self.coolerKey) as? String).flatMap(UUID.init)
        if let name = defaults.object(forKey: Self.modeKey) as? String, let stored = CoolerMode(rawValue: name) { mode = stored }
        if let data = defaults.object(forKey: Self.rulesKey) as? Data,
           let stored = try? JSONDecoder().decode(CoolerRules.self, from: data), stored.isValid { rules = stored }
    }
}
