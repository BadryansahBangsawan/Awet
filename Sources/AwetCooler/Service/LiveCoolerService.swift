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
    /// The mean of the last seconds. The hottest spot of the chip jumps by 30 degrees within a second, which nobody can read.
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

    /// The cooler was started and 0 W was not read since. Also true while nobody can reach it.
    public private(set) var mayRun = false

    /// Told once per episode. `NoticeGate` says when the same kind comes again.
    @ObservationIgnored public var onNotice: ((CoolerNotice) -> Void)?

    static let sampleEvery: TimeInterval = 10
    static let remembered: TimeInterval = 3600
    static let calm: TimeInterval = 5
    /// Weightiest first.
    private static let weight: [CoolerHold] = [
        .outOfReach, .tooHot, .dew, .noEffect, .chipUnreadable, .weakAdapter, .onBattery, .night, .drying,
    ]

    @ObservationIgnored private let power: @MainActor () -> CoolerPower
    @ObservationIgnored private let thermometer: any ChipThermometer
    @ObservationIgnored private let airKeeper: any AirKeeping
    @ObservationIgnored private let surroundings: any CoolerSurroundings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keeper: GuardProcess
    @ObservationIgnored private let isMarked: () -> Bool
    /// False while a guard runs that is not this service's.
    @ObservationIgnored private let clearMark: () -> Bool

    @ObservationIgnored private var cooler: UUID?
    @ObservationIgnored private var ladder = Ladder()
    @ObservationIgnored private var adapter = AdapterCheck()
    @ObservationIgnored private var gate = NoticeGate()
    @ObservationIgnored private var guardHolds: [CoolerHold] = []
    /// The answer to a search stays on the screen after the guard has gone.
    @ObservationIgnored private var answer: CoolerLink?
    /// A cooler left running is looked for once per start and per "off", not for ever.
    @ObservationIgnored private var hasLookedForIt = false
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isTicking = false
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var sleep = Sleep.awake
    @ObservationIgnored private var lastSample: TimeInterval?
    @ObservationIgnored private var recent: [(at: TimeInterval, chip: ChipTemperature)] = []

    private enum Sleep { case awake, asleep, wakingInTheDark }

    /// `program` is the guard, `folder` holds its lock file and its mark.
    public convenience init(
        program: URL, folder: URL, chip: any ChipThermometer, power: @escaping @MainActor () -> CoolerPower,
        defaults: UserDefaults = .standard
    ) {
        let mark = GuardMark(folder: folder)
        self.init(
            chip: chip, air: AirWatch(defaults: defaults), surroundings: MacSurroundings(), power: power, defaults: defaults,
            isMarked: { mark.isSet }, clearMark: { mark.clearIfNoGuardRuns() },
            launch: { GuardProgram(program: program, folder: folder, onReport: $0, onEnd: $1) })
    }

    init(
        chip: any ChipThermometer, air: any AirKeeping, surroundings: any CoolerSurroundings,
        power: @escaping @MainActor () -> CoolerPower, defaults: UserDefaults, isMarked: @escaping () -> Bool = { false },
        clearMark: @escaping () -> Bool = { false }, launch: @escaping GuardProcess.Launch
    ) {
        thermometer = chip
        airKeeper = air
        self.surroundings = surroundings
        self.power = power
        self.defaults = defaults
        self.isMarked = isMarked
        self.clearMark = clearMark
        keeper = GuardProcess(moment: { surroundings.moment }, isMarked: isMarked, launch: launch)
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
        hasLookedForIt = false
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
        let wasTicking = isTicking
        followTicking()
        if wasTicking, chip == nil { readChip() }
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
            hasLookedForIt = false
            if !keeper.isRunning { set(\.link, .idle) }
        }
        step()
    }

    public func confirmUnplugged() {
        if !keeper.isRunning {
            if clearMark() { return step() }
            // The guard of an Awet before still looks for it. A new one waits for that, and then clears the mark.
            hasLookedForIt = true
            keeper.letGo(starting: order(.off))
        }
        keeper.tellUnplugged()
        followTicking()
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
        // Without a reading the level is from before a lost link.
        if link == .connected, reading != nil, case .level = output { return true }
        return false
    }

    /// Looks at everything again and tells the guard what is new.
    private func step() {
        defer { followTicking() }
        guard isStarted, sleep == .awake else { return }
        let decision = decide()
        // Also when off: the cooler starts by itself as soon as it gets power, and then only the guard can stop it.
        let isWanted = keeper.isSearching || isKnown
        if !keeper.isRunning { set(\.mayRun, isMarked()) }
        if isWanted {
            keeper.want(order(decision.output))
        } else if keeper.isRunning {
            keeper.letGo()
        } else if mayRun, !hasLookedForIt {
            // Also a cooler this service forgot: the mark knows which.
            hasLookedForIt = true
            keeper.letGo(starting: order(.off))
        }
        let all = keeper.isRunning ? Set(guardHolds + decision.holds) : mayRun ? [.outOfReach] : []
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
        // A failed guard says the same: unplug it.
        if link == .guardFailed { news.insert(.guardFailed) } else if holds.contains(.outOfReach) { news.insert(.outOfReach) }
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
        // One that is only turned off may be from before the settings were lost: it is not taken into use.
        if isConnected, !keeper.isLettingGo, let found = report.cooler, found != cooler {
            cooler = found
            defaults.set(found.uuidString, forKey: Stored.coolerKey)
            set(\.isKnown, true)
        }
        showReading(isConnected ? report.reading : nil)
        set(\.output, report.output)
        set(\.mayRun, report.mayRun)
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
        } else if !keeper.isRunning {
            showNoGuard()
        } else if link == .connected {
            set(\.link, .reconnecting)
        }
        step()
    }

    private func showNoGuard() {
        hasLookedForIt = true
        adapter.forget()
        guardHolds = []
        showReading(nil)
        set(\.output, .off)
        set(\.mayRun, isMarked())
        set(\.holds, mayRun ? [.outOfReach] : [])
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
        // The cooler could not be reached for so long that letting go was given up.
        if wasRunning, !keeper.isRunning, !keeper.hasFailed { showNoGuard() }
        step()
        remember()
    }

    private func readChip() {
        guard !isReading, sleep == .awake else { return }
        // Switched off, the heat only matters to someone who looks.
        guard mode != .off || watchers > 0 else { return set(\.chip, nil) }
        isReading = true
        surroundings.read(thermometer) { [weak self] in self?.learn($0) }
    }

    private func learn(_ temperature: ChipTemperature?) {
        isReading = false
        guard isTicking, sleep == .awake else { return }
        set(\.chip, temperature.map(calmed))
        // The ladder looks at the readings themselves.
        if let hottest = temperature?.hottestC { ladder.read(hottest, at: surroundings.moment) }
        step()
    }

    private func calmed(_ new: ChipTemperature) -> ChipTemperature {
        let now = surroundings.moment
        recent = recent.filter { now - $0.at < Self.calm } + [(now, new)]
        func mean(_ part: (ChipTemperature) -> Double?) -> Double? {
            guard part(new) != nil else { return nil }
            let known = recent.compactMap { part($0.chip) }
            return known.reduce(0, +) / Double(known.count)
        }
        return ChipTemperature(cpuC: mean(\.cpuC), gpuC: mean(\.gpuC))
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
