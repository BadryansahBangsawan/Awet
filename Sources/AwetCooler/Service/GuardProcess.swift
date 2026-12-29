import AwetCore
import Foundation

/// Keeps the guard running for as long as it is wanted, and talks to it.
@MainActor
final class GuardProcess {
    typealias Launch = @MainActor (
        _ onReport: @escaping @MainActor (GuardReport) -> Void, _ onEnd: @escaping @MainActor () -> Void
    ) -> any GuardRun

    static let restarts = 3
    static let restartWindow: TimeInterval = 300
    /// After this the pipe is closed although the guard did not say that it let go.
    static let farewell: TimeInterval = 25

    var onReport: ((GuardReport) -> Void)?
    /// It ended by itself and was started again, or could not be.
    var onLoss: (() -> Void)?

    private(set) var hasFailed = false
    /// Until the guard found a cooler or gave a reason why not.
    var isSearching: Bool { search != nil }
    var isRunning: Bool { wish != nil }
    var isLettingGo: Bool { farewellSince != nil }

    private let launch: Launch
    private let moment: () -> TimeInterval
    private var run: (any GuardRun)?
    /// Tells a late word of an earlier run from the present one.
    private var runNumber = 0
    private var wish: GuardOrder?
    private var number = 0
    /// Reports about older orders are out of date.
    private var oldest = 0
    private var search: Int?
    private var farewellSince: TimeInterval?
    private var lastSent: TimeInterval = 0
    private var lastHeard: TimeInterval = 0
    private var losses: [TimeInterval] = []
    private var isPaused = false

    init(moment: @escaping () -> TimeInterval, launch: @escaping Launch) {
        self.moment = moment
        self.launch = launch
    }

    /// Starts the guard when it is not there. Numbers are given here.
    func want(_ order: GuardOrder) {
        guard !hasFailed, !isPaused else { return }
        farewellSince = nil
        if wish != order {
            wish = order
            if run != nil { return post() }
        }
        startIfNeeded()
    }

    /// Also tries again after the guard failed.
    func lookAround(_ order: GuardOrder) {
        forgetFailure()
        farewellSince = nil
        wish = order
        search = number + 1
        oldest = number + 1
        if run != nil { post() } else { startIfNeeded() }
    }

    func forgetFailure() {
        hasFailed = false
        losses = []
    }

    /// Off, checked, the connection given up, and then the guard ends.
    func letGo() {
        guard var order = wish, farewellSince == nil, !isPaused else { return }
        (order.output, order.letsGo) = (.off, true)
        wish = order
        farewellSince = moment()
        oldest = number + 1
        post()
    }

    /// Does not wait: without the pipe the guard turns the cooler off by itself.
    func stop() {
        run?.close()
        forgetRun()
        (wish, search, farewellSince, isPaused) = (nil, nil, nil, false)
    }

    /// The last word before sleep.
    func pause() {
        guard var order = wish, !isPaused else { return }
        order.output = .off
        wish = order
        oldest = number + 1
        post()
        isPaused = true
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        lastHeard = moment()
        guard run != nil else { return startIfNeeded() }
        if search != nil { search = number + 1 }
        post()
    }

    func tick() {
        guard run != nil, !isPaused else { return }
        let now = moment()
        if let farewellSince, now - farewellSince >= Self.farewell { return stop() }
        if now - lastHeard >= GuardTalk.patience {
            run?.kill()
            return lost()
        }
        if now - lastSent >= GuardTalk.renewal { post() }
    }

    private func startIfNeeded() {
        guard run == nil, wish != nil else { return }
        runNumber += 1
        let mine = runNumber
        lastHeard = moment()
        oldest = number + 1
        // A search that was not answered yet starts again with the new guard.
        if search != nil { search = number + 1 }
        run = launch({ [weak self] in self?.hear($0, from: mine) }, { [weak self] in self?.ended(mine) })
        post()
    }

    private func post() {
        guard var order = wish, let run else { return }
        number += 1
        order.number = number
        order.searches = search == number
        lastSent = moment()
        guard let line = try? JSONEncoder().encode(order) else { return }
        run.send(line)
    }

    private func hear(_ report: GuardReport, from sender: Int) {
        guard sender == runNumber, run != nil else { return }
        lastHeard = moment()
        guard report.number >= oldest else { return }
        if search != nil, [.connected, .notFound, .noPermission, .bluetoothOff].contains(report.link) { search = nil }
        let isGone = isLettingGo && report.link == .idle
        if isGone { stop() }
        onReport?(report)
    }

    private func ended(_ sender: Int) {
        guard sender == runNumber, run != nil else { return }
        lost()
    }

    private func lost() {
        forgetRun()
        // Asleep: it starts again on waking.
        guard !isPaused else { return }
        let now = moment()
        losses.removeAll { now - $0 >= Self.restartWindow }
        if losses.count >= Self.restarts {
            hasFailed = true
            (wish, search, farewellSince) = (nil, nil, nil)
        } else {
            losses.append(now)
            startIfNeeded()
        }
        onLoss?()
    }

    private func forgetRun() {
        run = nil
        runNumber += 1
    }
}
