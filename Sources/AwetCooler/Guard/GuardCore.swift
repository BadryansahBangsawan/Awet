import AwetCore
import Foundation

enum GuardEvent: Sendable {
    enum Radio: Sendable {
        case on, off, denied
        /// macOS still asks for the permission, or Bluetooth restarts.
        case unsure
    }
    /// No other guard is left. `mayRun` is the mark of the one before: it may have crashed while this cooler was on.
    case alone(mayRun: Bool, cooler: UUID? = nil)
    /// The answer to `.setMark`.
    case marked(Bool)
    case order(GuardOrder)
    /// The state of Bluetooth, first after `.open`.
    case radio(Radio)
    /// In dBm: the nearer, the higher.
    case found(UUID, signal: Int)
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
    /// Notes on the disk that this cooler may run. Nothing is started before `.marked(true)`.
    case setMark(UUID?)
    case clearMark
    case report(GuardReport)
    case allowSleep
    case exit
    /// The guard before never went away.
    case giveUp
}

/// Every rule that keeps the plate dry and the cooler from running unwatched. Knows no Bluetooth, timer or clock: events
/// go in with the time in seconds, actions come out. The time must also run while the Mac sleeps.
struct GuardCore {
    private enum Phase { case idle, searching, waiting, opening, ready, closing }

    static let searchTime: TimeInterval = 15
    /// After the first match, so that the nearest of several coolers is taken.
    static let collectTime: TimeInterval = 2
    /// macOS did not know the cooler: how long until it is asked again.
    static let missingPause: TimeInterval = 10
    static let openingPatience: TimeInterval = 10
    /// The guard before may need all of `farewell` to turn the cooler off.
    static let lockPatience: TimeInterval = 360
    static let firstWrite: TimeInterval = 1.6
    static let sleepPatience: TimeInterval = 10
    /// With a link, and without one while the cooler may run.
    static let exitPatience: TimeInterval = 20
    static let farewell: TimeInterval = 300
    static let outOfReachAfter: TimeInterval = 10
    static let markPause: TimeInterval = 10
    static let readingPatience: TimeInterval = 6
    /// How far ahead the fall of the plate is looked at: a second each until the next reading, for two lost writes and for the cooler to
    /// obey. A little more, because an answer comes later than the question.
    static let foresight: TimeInterval = 4.2
    /// Over which readings the fall is measured.
    static let fallWindow: TimeInterval = 3.5
    /// Level 1 as recorded on the owner's Mac (2026-12-30): the plate drops up to 5 degrees in the first second, then falls 2 a second at most,
    /// slower and slower, and settles. Off showed in the very next reading, and none of 1516 questions got lost. So it is looked ahead only
    /// to the next reading and the cooler's answer, over the last two seconds, and never at more than that fall.
    static let gentleForesight: TimeInterval = 1.6
    static let gentleWindow: TimeInterval = 2.3
    static let gentleFall: Double = 2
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
    /// After the plate came too near to the limit: for so long only a level up at a time, `climbPause` apart, and not to the level that
    /// brought it there. Going up and down all the time wears the Peltier and is heard. Down is never delayed.
    static let dewMemory: TimeInterval = 600
    static let climbPause: TimeInterval = 30
    /// Level 1 itself comes back sooner when the plate is this far above the limit again. Under a hot chip (recorded 2026-12-31, limit 26) that
    /// takes some 4 seconds; with 30 it cooled only a fifth of the time and swung between 28 and 38 degrees. The first second of level 1 takes
    /// up to 6 degrees, so 5 was too little: on an idle Mac it started six times a minute for one second. What stops it is the same.
    static let gentlePause: TimeInterval = 4.8
    static let gentleReturn: Double = 8
    static let hurriedPause: TimeInterval = 0.8
    static let turningRpm = 1000
    static let coolingWatts = 5

    // The link
    private var phase = Phase.idle
    private var shown = CoolerLink.idle
    private var isWanted = false
    private var isOpen = false
    private var radio = GuardEvent.Radio.unsure
    private var cooler: UUID?
    /// Waited for again when a search finds nothing.
    private var coolerBefore: UUID?
    private var searchEnds: TimeInterval?
    private var nearest: (cooler: UUID, signal: Int)?
    private var collectEnds: TimeInterval?
    /// Also for closing.
    private var openingEnds: TimeInterval?
    private var readyAt: TimeInterval = 0
    /// Since when no reading can come.
    private var unreachedSince: TimeInterval?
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
    private var endedAt: TimeInterval?
    private var hasExited = false

    // The guard before
    private(set) var isAlone = false
    /// While waiting for the guard before: whether its mark is there.
    var isMarkedByOther = false
    /// "Unplugged" was said while waiting for the guard before.
    private var wasUnplugged = false
    private var lockEnds: TimeInterval?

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
    /// The dew limit last took this level back.
    private var dewDrop: (at: TimeInterval, level: Int)?
    private var levelChangedAt = -TimeInterval.infinity
    private var fanFails = false
    private var isOffChecked = false
    /// True from the first command that starts something until 0 W was read, over the end of a guard.
    private var mayRun = false
    private var isMarked = false
    private var asksForMark = false
    /// The cooler the mark is about. nil when the mark does not say.
    private var markedCooler: UUID?
    /// The mark could not be written. Tried again then.
    private var markRetryAt: TimeInterval?

    private var holds: [CoolerHold] = []
    private var lastReport: GuardReport?
    private var actions: [GuardAction] = []

    /// When `.tick` is due. nil while nothing has to happen by itself.
    private(set) var nextTick: TimeInterval?

    mutating func handle(_ event: GuardEvent, at now: TimeInterval) -> [GuardAction] {
        guard !hasExited else { return [] }
        actions = []
        if !isAlone { lockEnds = lockEnds ?? now + Self.lockPatience }
        // Every order gets an answer, or Awet takes the guard for dead.
        if case .order = event { lastReport = nil }
        take(event, now)
        watchLink(now)
        drive(now)
        settleMark(now)
        if phase == .ready, now >= nextAsk {
            write(.askReading)
            nextAsk = now + 1
        }
        finish(now)
        nextTick = due(now)
        return actions
    }

    // MARK: Events

    private mutating func take(_ event: GuardEvent, _ now: TimeInterval) {
        switch event {
        case .alone(let isLeftOn, let cooler):
            isAlone = true
            lockEnds = nil
            if isLeftOn {
                isMarked = true
                markedCooler = cooler
                mayRun = !wasUnplugged
                // Its last command may not show yet.
                startedAt = now
                unreachedSince = now
            }
            if isWanted { open() }
        case .marked(let isWritten):
            asksForMark = false
            if isWritten { (isMarked, markedCooler) = (true, cooler) }
            markRetryAt = isWritten ? nil : now + Self.markPause
        case .order(let new): take(new, now)
        case .radio(let state): take(state, now)
        case .found(let id, let signal):
            guard phase == .searching else { return }
            collectEnds = collectEnds ?? now + Self.collectTime
            // One that was left on comes before any other.
            let weight = mayRun && id == markedCooler ?? coolerBefore ? Int.max : signal
            if weight > nearest?.signal ?? .min { nearest = (id, weight) }
        case .missing:
            guard phase == .waiting else { return }
            shown = .notFound
            retryAt = now + Self.missingPause
        case .connected:
            guard phase == .waiting else { return }
            phase = .opening
            openingEnds = now + Self.openingPatience
        case .ready:
            guard phase == .waiting || phase == .opening else { return }
            phase = .ready
            shown = .connected
            readyAt = now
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
            unreachedSince = nil
            reading = new
            readingAt = now
            plates.append((now, Double(new.plateC)))
            plates.removeAll { now - $0.at > Self.fallWindow }
            if new.hotC >= 60 { isTooHot = true } else if new.hotC < 50 { isTooHot = false }
            checkOff(now)
        case .tick: break
        case .awetGone, .quit: endedAt = endedAt ?? now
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
        guard endedAt == nil else { return }
        order = new
        orderAt = now
        if new.isUnplugged { forgetUnplugged() }
        guard !new.letsGo else {
            if phase == .searching {
                if isAlone, !mayRun { coolerBefore = nil }
                endSearch()
            }
            return
        }
        if new.searches, phase != .ready, phase != .opening, phase != .closing {
            if phase == .waiting { actions.append(.disconnect) }
            coolerBefore = cooler ?? leftOn ?? new.cooler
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
        }
    }

    /// A cooler that answers has power, whatever the user says.
    private mutating func forgetUnplugged() {
        guard isAlone else {
            wasUnplugged = true
            return
        }
        if phase != .ready, phase != .opening { mayRun = false }
    }

    /// The one an earlier guard left on, when its mark says which.
    private var leftOn: UUID? { mayRun ? markedCooler : nil }

    /// Also to turn off a cooler that an earlier guard left on, even when Awet does not know it any more.
    private mutating func waitForKnownCooler() {
        guard cooler == nil, phase == .idle, let known = leftOn ?? order?.cooler, mayRun || order?.letsGo == false && endedAt == nil
        else { return }
        cooler = known
        phase = .waiting
        shown = .reconnecting
        if radio == .on { actions.append(.connect(known)) } else { open() }
    }

    /// Bluetooth is not touched while another guard uses it.
    private mutating func open() {
        isWanted = true
        guard isAlone, !isOpen else { return }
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
        collectEnds = nil
        nearest = nil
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
                collectEnds = nil
                nearest = nil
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
        if wasThere { unreachedSince = unreachedSince ?? now }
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
        waitForKnownCooler()
        if phase == .searching, let nearest, now >= min(collectEnds ?? now, searchEnds ?? now) {
            actions.append(.stopSearch)
            actions.append(.connect(nearest.cooler))
            cooler = nearest.cooler
            phase = .waiting
            searchEnds = now + 10
            collectEnds = nil
            self.nearest = nil
        }
        if let ends = searchEnds, now >= ends {
            if phase == .searching { endSearch() }
            searchEnds = nil
            shown = .notFound
        }
        if let at = retryAt, now >= at {
            retryAt = nil
            if phase == .waiting, let cooler { actions.append(.connect(cooler)) }
        }
        // Bluetooth never said that it closed: on as if it had.
        if let ends = openingEnds, now >= ends { if phase == .closing { lose(now) } else { close(now) } }
        guard phase == .ready else { return }
        if now - readingAt >= Self.readingPatience, !isSilent {
            isSilent = true
            unreachedSince = unreachedSince ?? now
            reading = nil
            plates = []
            forgetCommands()
        }
        // Off was sent every second meanwhile. A fresh connection may hear it.
        if now - readingAt >= 2 * Self.readingPatience { close(now) }
    }

    private mutating func close(_ now: TimeInterval) {
        phase = .closing
        shown = .reconnecting
        openingEnds = now + Self.openingPatience
        actions.append(.disconnect)
    }

    // MARK: Deciding

    private var isUrgent: Bool { endedAt != nil || isSleeping || isSilent || order?.letsGo == true }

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
        var running = toldLevel
        // Before a start that did not work is repeated, the room is looked at again: the plate fell meanwhile.
        if running > 0, !isConfirmed, sends < 4, now - sentAt >= Self.levelPause { running = Self.nearest(reading.watts) ?? 0 }
        if isDewNear(now) || running == 0 && room < Self.dewReturn { return (fan, [.dew]) }
        let safe = (1...5).last { Double(CoolerOutput.level($0).expectedWatts) * Self.roomPerWatt <= room } ?? 1
        let level = min(wanted, max(safe, running))
        guard let dewDrop, now - dewDrop.at < Self.dewMemory else { return (.level(level), level < wanted ? [.dew] : []) }
        let present = toldLevel, since = now - levelChangedAt
        guard present > 0 else {
            guard since >= (room >= Self.gentleReturn ? Self.gentlePause : Self.climbPause) else { return (fan, [.dew]) }
            return (.level(1), [.dew])
        }
        let next = min(level, since >= Self.climbPause && present + 1 < max(dewDrop.level, 2) ? present + 1 : present)
        // Until it has stayed on for a while it may stop any moment: the reason does not come and go with it.
        return (.level(next), next < wanted || since < Self.climbPause ? [.dew] : [])
    }

    /// 0 for fan only, off and not known.
    private var toldLevel: Int { if case .level(let level) = told { level } else { 0 } }

    private mutating func noteLevel(_ target: CoolerOutput, isHeld: Bool, _ now: TimeInterval) {
        var new = 0
        if case .level(let level) = target { new = level }
        guard new != toldLevel else { return }
        levelChangedAt = now
        if new == 0, isHeld { dewDrop = (now, toldLevel) }
    }

    /// Whether the plate is at the limit, or gets there soon if it goes on falling like this.
    private func isDewNear(_ now: TimeInterval) -> Bool {
        guard let last = plates.last, let first = plates.first else { return true }
        // A missing answer: the plate went on falling meanwhile.
        let missed = now - last.at > 1.5 ? now - last.at : 0
        if toldLevel == 1 {
            // One degree may only be rounding.
            let before = plates.first { $0.at < last.at && last.at - $0.at <= Self.gentleWindow && $0.plate - last.plate >= 2 }
            let fall = before.map { min(($0.plate - last.plate + 0.5) / (last.at - $0.at), Self.gentleFall) } ?? 0
            return last.plate - (fall * Self.gentleForesight + Self.gentleFall * missed) <= limit
        }
        // Whole degrees hide a part of the fall: half a degree is added. The steepest stretch counts, because an average lags behind a
        // sudden fall, but one degree in a short time may only be rounding.
        let fall = plates.filter { $0.at < last.at && $0.plate - last.plate >= ($0.at == first.at ? 1 : 2) }
            .map { ($0.plate - last.plate + 0.5) / (last.at - $0.at) }.max() ?? 0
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
        if target != .off, !isMarked || markedCooler != cooler {
            // Without the mark the next guard would not know of a cooler that runs.
            askForMark(now)
            if asksForMark { return }
            target = .off
            why = [.noEffect]
        }
        noteLevel(target, isHeld: why.contains(.dew), now)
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
        if hasNoEffect || fanFails, !why.contains(.noEffect) { why.append(.noEffect) }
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

    private mutating func askForMark(_ now: TimeInterval) {
        guard !asksForMark, now >= markRetryAt ?? now else { return }
        asksForMark = true
        actions.append(.setMark(cooler))
    }

    /// Also for a cooler that somebody else started. `mayRun` ends only with a checked 0 W.
    private mutating func settleMark(_ now: TimeInterval) {
        if mayRun {
            // The mark may be about another cooler, or say nothing: this one is on.
            if !isMarked || markedCooler != cooler && reading?.watts ?? 0 > 0 { askForMark(now) }
        } else if isMarked, !asksForMark {
            (isMarked, markedCooler) = (false, nil)
            actions.append(.clearMark)
        }
    }

    // MARK: Ending

    /// Nothing runs that somebody would have to turn off. Not known before the mark of the guard before was read.
    private var isSafe: Bool { isAlone && !mayRun && (phase != .ready || isOffChecked) }

    /// When it ends although the cooler may run. The mark stays for the next guard.
    private func exitLimit(_ now: TimeInterval) -> TimeInterval? {
        guard let endedAt, isAlone else { return nil }
        if phase == .ready { return max(endedAt, readyAt) + Self.exitPatience }
        // No cooler is known, so none can be reached.
        return cooler == nil && phase != .searching ? now : endedAt + Self.farewell
    }

    /// From when on the user has to know that nobody steers a cooler that may run.
    private var outOfReachAt: TimeInterval? {
        // The guard before has its 5 minutes: with a link it would need only seconds.
        guard isAlone else { return isLeftByOther ? lockEnds.map { $0 - Self.lockPatience + Self.outOfReachAfter } : nil }
        return mayRun ? unreachedSince.map { $0 + Self.outOfReachAfter } : nil
    }

    private var isLeftByOther: Bool { !isAlone && isMarkedByOther && !wasUnplugged }

    private mutating func finish(_ now: TimeInterval) {
        if order?.letsGo == true, isSafe, endedAt == nil, shown != .idle || phase != .idle {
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
        let isOutOfReach = now >= outOfReachAt ?? .infinity
        let report = GuardReport(
            number: order?.number ?? 0, link: link, cooler: cooler, reading: reading, output: output,
            holds: (isOutOfReach ? [.outOfReach] : []) + holds, isOffChecked: isOffChecked, mayRun: mayRun || isLeftByOther)
        if report != lastReport {
            lastReport = report
            actions.append(.report(report))
        }
        if let ends = sleepEnds, isSafe || now >= ends {
            sleepEnds = nil
            actions.append(.allowSleep)
        }
        if endedAt != nil, isSafe || now >= exitLimit(now) ?? .infinity {
            hasExited = true
            actions.append(.exit)
        } else if let ends = lockEnds, now >= ends {
            hasExited = true
            actions.append(.giveUp)
        }
    }

    private var link: CoolerLink {
        if !isWanted || order?.letsGo == true && phase == .idle {
            if !isAlone, order != nil { return .reconnecting }
            return mayRun ? .notFound : .idle
        }
        switch radio {
        case .off: return .bluetoothOff
        case .denied: return .noPermission
        case .on, .unsure: return isSilent ? .reconnecting : shown
        }
    }

    private func due(_ now: TimeInterval) -> TimeInterval? {
        guard !hasExited else { return nil }
        let notice = outOfReachAt.flatMap { $0 > now ? $0 : nil }
        return [lockEnds, searchEnds, collectEnds, openingEnds, retryAt, sleepEnds, exitLimit(now), notice, phase == .ready ? nextAsk : nil]
            .compactMap { $0 }.min()
    }
}
