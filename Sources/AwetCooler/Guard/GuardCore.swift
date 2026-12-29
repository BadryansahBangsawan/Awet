import AwetCore
import Foundation

enum GuardEvent: Sendable {
    enum Radio: Sendable {
        case on, off, denied
        /// macOS still asks for the permission, or Bluetooth restarts.
        case unsure
    }
    case order(GuardOrder)
    /// The state of Bluetooth, first after `.open`.
    case radio(Radio)
    case found(UUID)
    /// macOS does not know this identifier.
    case missing
    /// The link is there, its characteristics are not yet.
    case connected
    /// Commands can be written.
    case ready
    /// Lost, closed or not made.
    case lost
    case reading(CoolerReading)
    case tick
    case awetGone
    /// SIGTERM and friends.
    case quit
    case willSleep, didWake
}

enum GuardAction: Equatable, Sendable {
    /// Start Bluetooth. Asks for the permission the first time.
    case open
    case search, stopSearch
    /// Waits for this cooler as long as it takes.
    case connect(UUID)
    case disconnect
    case write(CoolerCommand)
    case report(GuardReport)
    case allowSleep
    case exit
}

/// Every rule that keeps the plate dry and the cooler from running unwatched. Knows no Bluetooth, timer or clock: events
/// go in with the time in seconds, actions come out. The time must also run while the Mac sleeps.
struct GuardCore {
    private enum Phase { case idle, searching, waiting, opening, ready, closing }

    static let searchTime: TimeInterval = 15
    static let firstWrite: TimeInterval = 1.6
    static let sleepPatience: TimeInterval = 10
    static let exitPatience: TimeInterval = 20
    static let readingPatience: TimeInterval = 6
    /// How far ahead the fall of the plate is looked at.
    static let foresight: TimeInterval = 3
    /// Cooling starts only this far above the limit.
    static let dewReturn: Double = 3
    /// Going through level 1 to the fan cools for a second or two.
    static let startMargin: Double = 2
    /// Degrees per watt that a level may need before it can be stopped again: 2 degrees a second at 40 W for 5 seconds
    /// (the fall shows late, a write gets lost, the cooler takes a second). A higher level starts only with that much room.
    static let roomPerWatt: Double = 0.25
    /// Sooner than this the readings may not show a start yet, so 0 W proves nothing.
    static let startShows: TimeInterval = 2
    /// Between two tries: 2 seconds, or every reading when it is urgent. A little less, because readings do not come to the millisecond.
    static let levelPause: TimeInterval = 1.8
    static let hurriedPause: TimeInterval = 0.8
    static let turningRpm = 1000
    static let coolingWatts = 5

    // The link
    private var phase = Phase.idle
    private var shown = CoolerLink.idle
    private var isOpen = false
    private var radio = GuardEvent.Radio.unsure
    private var cooler: UUID?
    /// Waited for again when a search finds nothing.
    private var coolerBefore: UUID?
    private var searchEnds: TimeInterval?
    private var openingEnds: TimeInterval?
    private var retryAt: TimeInterval?
    private var writesFrom: TimeInterval = 0
    private var nextAsk: TimeInterval = 0

    // What Awet wants
    private var order: GuardOrder?
    private var orderAt: TimeInterval = 0
    private var isSleeping = false
    private var sleepEnds: TimeInterval?
    /// Orders up to this number are from before the sleep.
    private var sleptNumber: Int?
    private var exitEnds: TimeInterval?
    private var hasExited = false

    // What the cooler says
    private var reading: CoolerReading?
    private var readingAt: TimeInterval = 0
    private var plates: [(at: TimeInterval, plate: Double)] = []
    private var isSilent = false
    private var isTooHot = false

    // What it was told
    private var output = CoolerOutput.off
    /// nil after every new connection: then nothing is known.
    private var told: CoolerOutput?
    private var lastCommand: CoolerCommand?
    private var sentAt: TimeInterval = 0
    private var sends = 0
    private var isConfirmed = false
    private var startedAt = -TimeInterval.infinity
    private var levelBefore: Int?
    private var lightTold: Bool?
    private var hasNoEffect = false
    private var fanFails = false
    private var isOffChecked = false
    /// True from the first command that starts something until 0 W was read.
    private var mayRun = false

    private var holds: [CoolerHold] = []
    private var lastReport: GuardReport?
    private var actions: [GuardAction] = []

    /// When `.tick` is due. nil while nothing has to happen by itself.
    private(set) var nextTick: TimeInterval?

    mutating func handle(_ event: GuardEvent, at now: TimeInterval) -> [GuardAction] {
        guard !hasExited else { return [] }
        actions = []
        // Every order gets an answer, or Awet takes the guard for dead.
        if case .order = event { lastReport = nil }
        take(event, now)
        watchLink(now)
        drive(now)
        if phase == .ready, now >= nextAsk {
            write(.askReading)
            nextAsk = now + 1
        }
        finish(now)
        nextTick = due()
        return actions
    }

    // MARK: Events

    private mutating func take(_ event: GuardEvent, _ now: TimeInterval) {
        switch event {
        case .order(let new): take(new, now)
        case .radio(let state): take(state, now)
        case .found(let id):
            guard phase == .searching else { return }
            actions.append(.stopSearch)
            cooler = id
            phase = .waiting
            searchEnds = now + 10
            actions.append(.connect(id))
        case .missing:
            guard phase == .waiting else { return }
            phase = .idle
            shown = .notFound
        case .connected:
            guard phase == .waiting else { return }
            phase = .opening
            openingEnds = now + 10
        case .ready:
            guard phase == .waiting || phase == .opening else { return }
            phase = .ready
            shown = .connected
            openingEnds = nil
            searchEnds = nil
            retryAt = nil
            isOffChecked = false
            writesFrom = now + Self.firstWrite
            nextAsk = writesFrom
            readingAt = writesFrom
        case .lost: lose(now)
        case .reading(let new):
            guard phase == .ready else { return }
            isSilent = false
            reading = new
            readingAt = now
            plates.append((now, Double(new.plateC)))
            plates.removeAll { now - $0.at > Self.foresight + 0.5 }
            if new.hotC >= 60 { isTooHot = true } else if new.hotC < 50 { isTooHot = false }
            checkOff(now)
        case .tick: break
        case .awetGone, .quit: exitEnds = exitEnds ?? now + Self.exitPatience
        case .willSleep:
            isSleeping = true
            sleepEnds = now + Self.sleepPatience
        case .didWake:
            isSleeping = false
            sleepEnds = nil
            sleptNumber = order?.number
            // Nothing could answer during the sleep.
            readingAt = now
            plates = []
        }
    }

    private mutating func take(_ new: GuardOrder, _ now: TimeInterval) {
        guard exitEnds == nil else { return }
        order = new
        orderAt = now
        guard !new.letsGo else {
            if phase == .searching {
                if !mayRun { coolerBefore = nil }
                endSearch()
            }
            return
        }
        if new.searches, phase != .ready, phase != .opening, phase != .closing {
            if phase == .waiting { actions.append(.disconnect) }
            coolerBefore = cooler ?? new.cooler
            cooler = nil
            retryAt = nil
            phase = .searching
            shown = .searching
            searchEnds = nil
            switch radio {
            case .unsure: open()
            case .on: startSearch(now)
            case .off, .denied: endSearch()
            }
        } else if cooler == nil, phase == .idle, let known = new.cooler {
            cooler = known
            phase = .waiting
            shown = .reconnecting
            if radio == .on { actions.append(.connect(known)) } else { open() }
        }
    }

    private mutating func open() {
        guard !isOpen else { return }
        isOpen = true
        actions.append(.open)
    }

    private mutating func startSearch(_ now: TimeInterval) {
        actions.append(.search)
        searchEnds = now + Self.searchTime
    }

    /// Nothing found, or no Bluetooth to look with: back to waiting for the cooler known before.
    private mutating func endSearch() {
        if searchEnds != nil { actions.append(.stopSearch) }
        searchEnds = nil
        cooler = coolerBefore
        phase = cooler == nil ? .idle : .waiting
        shown = cooler == nil ? .notFound : .reconnecting
        if let cooler, radio == .on { actions.append(.connect(cooler)) }
    }

    private mutating func take(_ state: GuardEvent.Radio, _ now: TimeInterval) {
        let before = radio
        radio = state
        guard state == .on else {
            if phase != .searching {
                lose(now)
            } else if state == .unsure {
                // The search goes on, with its full time, once Bluetooth is there.
                searchEnds = nil
            } else {
                endSearch()
            }
            retryAt = nil
            return
        }
        guard before != .on else { return }
        if phase == .searching { startSearch(now) } else if phase == .waiting, let cooler { actions.append(.connect(cooler)) }
    }

    private mutating func lose(_ now: TimeInterval) {
        guard phase != .idle, phase != .searching else { return }
        let wasThere = phase == .ready || phase == .closing
        if phase != .waiting { shown = .reconnecting }
        phase = .waiting
        openingEnds = nil
        reading = nil
        plates = []
        isSilent = false
        isTooHot = false
        forgetCommands()
        guard radio == .on, let cooler else { return }
        // A connection that fails at once must not be tried in a tight loop.
        if wasThere { actions.append(.connect(cooler)) } else { retryAt = now + 2 }
    }

    private mutating func forgetCommands() {
        told = nil
        lastCommand = nil
        lightTold = nil
        levelBefore = nil
        hasNoEffect = false
        fanFails = false
    }

    // MARK: The link

    private mutating func watchLink(_ now: TimeInterval) {
        if let ends = searchEnds, now >= ends {
            if phase == .searching { endSearch() }
            searchEnds = nil
            shown = .notFound
        }
        if let at = retryAt, now >= at {
            retryAt = nil
            if phase == .waiting, let cooler { actions.append(.connect(cooler)) }
        }
        if let ends = openingEnds, now >= ends { close() }
        guard phase == .ready else { return }
        if now - readingAt >= Self.readingPatience, !isSilent {
            isSilent = true
            reading = nil
            plates = []
            forgetCommands()
        }
        // Off was sent every second meanwhile. A fresh connection may hear it.
        if now - readingAt >= 2 * Self.readingPatience { close() }
    }

    private mutating func close() {
        phase = .closing
        shown = .reconnecting
        openingEnds = nil
        actions.append(.disconnect)
    }

    // MARK: Deciding

    private var isUrgent: Bool { exitEnds != nil || isSleeping || isSilent || order?.letsGo == true }

    private var limit: Double {
        guard let asked = order?.lowestPlateC, asked.isFinite else { return GuardTalk.carefulLimit }
        return max(asked, GuardTalk.coldestLimit)
    }

    /// What the cooler should do now, before it is asked whether it can.
    private func decide(_ now: TimeInterval) -> (CoolerOutput, [CoolerHold]) {
        guard !isUrgent, let order, now - orderAt < GuardTalk.patience else { return (.off, []) }
        if let sleptNumber, order.number <= sleptNumber { return (.off, []) }
        guard order.output != .off, let reading else { return (.off, []) }
        guard !isTooHot else { return (.off, [.tooHot]) }

        let room = Double(reading.plateC) - limit
        let fan: CoolerOutput = isStanding(reading) && room < Self.startMargin ? .off : .fanOnly
        guard case .level(let asked) = order.output else { return (fan, fan == .off ? [.dew] : []) }
        guard asked >= 1 else { return (.off, []) }
        let wanted = min(asked, 5)
        var running = 0
        if case .level(let level) = told { running = level }
        // Before a start that did not work is repeated, the room is looked at again: the plate fell meanwhile.
        if running > 0, !isConfirmed, sends < 4, now - sentAt >= Self.levelPause { running = Self.nearest(reading.watts) ?? 0 }
        if isDewNear(now) || running == 0 && room < Self.dewReturn { return (fan, [.dew]) }
        let safe = (1...5).last { Double(CoolerOutput.level($0).expectedWatts) * Self.roomPerWatt <= room } ?? 1
        let level = min(wanted, max(safe, running))
        return (.level(level), level < wanted ? [.dew] : [])
    }

    /// Whether the plate is at the limit, or gets there soon if it goes on falling like this.
    private func isDewNear(_ now: TimeInterval) -> Bool {
        guard let last = plates.last, let first = plates.first else { return true }
        var fall = 0.0
        // Whole degrees hide a part of the fall: half a degree is added.
        if last.at > first.at, first.plate > last.plate { fall = (first.plate - last.plate + 0.5) / (last.at - first.at) }
        if plates.count > 1 {
            // The average lags behind a sudden fall. One degree may only be rounding.
            let previous = plates[plates.count - 2]
            if previous.plate - last.plate >= 2, last.at > previous.at { fall = max(fall, (previous.plate - last.plate) / (last.at - previous.at)) }
        }
        // A missing answer: the plate went on falling meanwhile.
        let missed = now - last.at > 1.5 ? now - last.at : 0
        return last.plate - fall * (Self.foresight + missed) <= limit
    }

    /// From here "fan only" would leave the fan still.
    private func isStanding(_ reading: CoolerReading) -> Bool {
        reading.watts == 0 || reading.watts < Self.coolingWatts && reading.rpm < Self.turningRpm
    }

    // MARK: Telling and checking

    private mutating func drive(_ now: TimeInterval) {
        guard phase == .ready, now >= writesFrom else {
            holds = []
            return
        }
        var (target, why) = decide(now)
        if target != .fanOnly, target != .off { fanFails = false }
        if order?.output == .off { fanFails = false }
        if target == .fanOnly, fanFails { target = .off }
        switch target {
        case .off: driveOff(now)
        case .fanOnly: driveFan(now, isHurried: why.contains(.dew))
        case .level(let level): driveLevel(level, now)
        }
        // The fan did not come: off instead, in the same moment.
        if target == .fanOnly, fanFails { driveOff(now) }
        if output != .off, told != .off, reading != nil, let light = order?.light, light != lightTold {
            lightTold = light
            write(.light(light))
        }
        if hasNoEffect || fanFails { why.append(.noEffect) }
        holds = why
    }

    private mutating func driveOff(_ now: TimeInterval) {
        // Just connected: look first, unless there is no time.
        if reading == nil, !isUrgent { return }
        if told == nil, let reading, reading.watts == 0, now - startedAt >= Self.startShows {
            begin(.off)
            isOffChecked = true
            mayRun = false
            return
        }
        if told != .off { begin(.off) } else if isOffChecked || now - sentAt < Self.hurriedPause { return }
        if sends >= 4 { hasNoEffect = true }
        lightTold = nil
        send([.off], now)
    }

    /// 0 W counts only after the last off, and once an earlier start would show.
    private mutating func checkOff(_ now: TimeInterval) {
        guard let reading else { return }
        if reading.watts > 0 {
            mayRun = true
            isOffChecked = false
        } else if told == .off, now - startedAt >= Self.startShows {
            isOffChecked = true
            mayRun = false
            hasNoEffect = false
        }
    }

    private mutating func driveFan(_ now: TimeInterval, isHurried: Bool) {
        guard let reading else { return }
        if told != .fanOnly { begin(.fanOnly) }
        if reading.watts > 0, reading.watts < Self.coolingWatts, reading.rpm >= Self.turningRpm {
            isConfirmed = true
            sends = 0
            return
        }
        let isStarting = isStanding(reading) || lastCommand == .level(1) && reading.rpm < Self.turningRpm
        let commands: [CoolerCommand] = isStarting ? [.fanOnly(false), .level(1)] : [.fanOnly(true)]
        // Once the fan turns, the second step does not wait.
        if commands.last != lastCommand {
            sends = 0
        } else if sends > 0, now - sentAt < (isHurried ? Self.hurriedPause : Self.levelPause) {
            return
        }
        guard sends < (isHurried ? 3 : 4) else {
            fanFails = true
            return
        }
        isConfirmed = false
        send(commands, now)
    }

    private mutating func driveLevel(_ level: Int, _ now: TimeInterval) {
        guard let reading else { return }
        if told != .level(level) {
            var before: Int?
            if case .level(let old) = told, isConfirmed { before = old }
            begin(.level(level))
            levelBefore = before
        } else if !isConfirmed, sends > 0, readingAt > sentAt, Self.nearest(reading.watts) == level {
            isConfirmed = true
            hasNoEffect = false
        }
        guard !isConfirmed, sends == 0 || now - sentAt >= Self.levelPause else { return }
        guard sends < 4 else {
            // A weak adapter gives less than the level asks. That is an effect, and Awet judges it.
            let isWeak = reading.watts >= Self.coolingWatts && reading.watts < CoolerOutput.level(level).expectedWatts
                && Self.nearest(reading.watts) != levelBefore
            hasNoEffect = !isWeak
            return
        }
        // Whether it is in fan only is not always known, and a level does not end that.
        send([.fanOnly(false), .level(level)], now)
    }

    /// nil for fan only and off.
    private static func nearest(_ watts: Int) -> Int? {
        guard watts >= coolingWatts else { return nil }
        return (1...5).min { abs(CoolerOutput.level($0).expectedWatts - watts) < abs(CoolerOutput.level($1).expectedWatts - watts) }
    }

    private mutating func begin(_ new: CoolerOutput) {
        told = new
        output = new
        lastCommand = nil
        sends = 0
        isConfirmed = false
        hasNoEffect = false
        isOffChecked = false
    }

    private mutating func send(_ commands: [CoolerCommand], _ now: TimeInterval) {
        commands.forEach { write($0) }
        lastCommand = commands.last
        sentAt = now
        sends += 1
        if commands != [.off] {
            startedAt = now
            mayRun = true
        }
    }

    private mutating func write(_ command: CoolerCommand) { actions.append(.write(command)) }

    // MARK: Ending

    /// Nothing runs that somebody would have to turn off.
    private var isSafe: Bool { !mayRun && (phase != .ready || isOffChecked) }

    private mutating func finish(_ now: TimeInterval) {
        if order?.letsGo == true, isSafe, exitEnds == nil, shown != .idle || phase != .idle {
            if phase != .idle { actions.append(.disconnect) }
            phase = .idle
            shown = .idle
            cooler = nil
            coolerBefore = nil
            reading = nil
            plates = []
            searchEnds = nil
            openingEnds = nil
            retryAt = nil
            forgetCommands()
        }
        let report = GuardReport(
            number: order?.number ?? 0, link: link, cooler: cooler, reading: reading, output: output, holds: holds, isOffChecked: isOffChecked)
        if report != lastReport {
            lastReport = report
            actions.append(.report(report))
        }
        if let ends = sleepEnds, isSafe || now >= ends {
            sleepEnds = nil
            actions.append(.allowSleep)
        }
        if let ends = exitEnds, isSafe || now >= ends {
            hasExited = true
            actions.append(.exit)
        }
    }

    private var link: CoolerLink {
        if !isOpen || order?.letsGo == true && phase == .idle { return .idle }
        switch radio {
        case .off: return .bluetoothOff
        case .denied: return .noPermission
        case .on, .unsure: return isSilent ? .reconnecting : shown
        }
    }

    private func due() -> TimeInterval? {
        guard !hasExited else { return nil }
        return [searchEnds, openingEnds, retryAt, sleepEnds, exitEnds, phase == .ready ? nextAsk : nil].compactMap { $0 }.min()
    }
}
