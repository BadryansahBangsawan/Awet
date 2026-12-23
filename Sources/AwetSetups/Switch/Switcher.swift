import AwetCore
import Foundation

/// Carries out a plan: quits, opens in order, puts windows in place.
struct Switcher: Sendable {
    enum Step: Sendable {
        case phase(SetupRun.Phase)
        case item(UUID, SetupRun.Item.State)
        case page(UUID, browser: Int32)
    }
    static let openLimit = 20.0, quitLimit = 5.0

    let outside: Outside
    let runner: CommandRunner
    let planner: Planner

    // MARK: Closing

    func close(_ plan: SwitchPlan, answers: SwitchAnswers, kept: [AppReference]) async -> [SetupReport.Closed] {
        let running = await outside.apps.running().filter { Planner.mayClose($0, own: outside.ownBundleID, kept: kept) }
        let keepOpen = Set(answers.keepOpen.map { $0.lowercased() }), yes = Set(answers.closeRunningWork.map { $0.lowercased() })
        var shown: [String: [RunningJob]] = [:], wanted: [AppReference] = plan.closes.filter { !keepOpen.contains($0.bundleID.lowercased()) }
        for case .runningWork(let app, let jobs) in plan.questions {
            shown[app.bundleID.lowercased()] = jobs
            wanted.append(app)
        }
        var results: [SetupReport.Closed] = [], leaving: [(AppReference, [Int32])] = []
        for app in wanted where !Task.isCancelled {
            let id = app.bundleID.lowercased()
            let processes = running.filter { $0.app.isSameApp(as: app) }
            guard !processes.isEmpty else { continue }
            // Work can start between the plan and this moment, so look again right before the quit.
            let work = await planner.work(in: processes)[id] ?? RunningWork(unsure: true)
            // A yes covers the jobs the user saw, nothing that started later.
            let agreed = shown[id].map { jobs in yes.contains(id) && Set(work.jobs.map(\.id)).isSubset(of: jobs.map(\.id)) && (!work.unsure || jobs.isEmpty) }
            guard agreed ?? work.isIdle else {
                results.append(SetupReport.Closed(
                    app: app, outcome: .runningWork(work.jobs), wasDeclined: shown[id] != nil && !yes.contains(id)))
                continue
            }
            for process in processes { await outside.apps.quit(process.pid) }
            leaving.append((app, processes.map(\.pid)))
        }
        // The apps quit side by side. One that asks about unsaved work does not hold up the rest.
        var waited = 0.0
        while waited < Self.quitLimit, !Task.isCancelled, await anyRunning(leaving.flatMap(\.1)) {
            await outside.clock.sleep(0.2)
            waited += 0.2
        }
        for (app, pids) in leaving {
            results.append(SetupReport.Closed(app: app, outcome: await anyRunning(pids) ? .stayedOpen : .closed))
        }
        return results
    }

    /// Some apps need longer to quit than Awet waits, or are closed by hand. By now they may be gone.
    func lookAgain(at closes: [SetupReport.Closed]) async -> [SetupReport.Closed] {
        guard closes.contains(where: { $0.outcome != .closed }) else { return closes }
        let running = await outside.apps.running()
        return closes.map { close in
            guard close.outcome != .closed, !running.contains(where: { $0.app.isSameApp(as: close.app) }) else { return close }
            return SetupReport.Closed(app: close.app, outcome: .closed)
        }
    }

    private func anyRunning(_ pids: [Int32]) async -> Bool {
        for pid in pids where await outside.apps.isRunning(pid) { return true }
        return false
    }

    // MARK: Opening

    func open(_ item: SetupItem, approved: Bool, pages: [UUID: Int32], tell: @MainActor @Sendable (Step) -> Void) async -> ItemOutcome {
        guard !Task.isCancelled else { return .cancelled }
        guard approved || !Resolver(outside: outside).runsCode(item.content) else { return .waitsForApproval }
        let target: Resolver.Target, app: AppReference?
        switch await Resolver(outside: outside).find(item.content) {
        case .missing(let reason): return .notFound(reason)
        case .badAddress: return .failed(.badAddress)
        case .target(let found, let uses): (target, app) = (found, uses)
        }
        let running = await outside.apps.running()
        let process = app.flatMap { app in running.first { $0.app.isSameApp(as: app) } }
        if await planner.isOpen(item.id, target, app: app, running: running, pages: pages) {
            if case .page(let url, _) = target, let app, await outside.pages.showTab(url.absoluteString, in: app) { return .alreadyOpen }
            if let process { await outside.apps.bringForward(process.pid) }
            return .alreadyOpen
        }
        switch target {
        case .app(let url):
            return await launch(url).1
        case .document(let url, let place):
            return await attempt { try await outside.apps.open([url], with: place) }
        case .page(let url, let browser):
            // The browser first: a cold start can swallow the first address, and a second launch would open it twice.
            var pid = process?.pid
            if pid == nil, let browser {
                let (started, outcome) = await launch(browser)
                guard outcome == .opened else { return outcome }
                pid = started
            }
            let outcome = await attempt { try await outside.apps.open([url], with: browser) }
            if outcome == .opened, let pid { await tell(.page(item.id, browser: pid)) }
            return outcome
        case .command(let text, let folder, let terminal):
            let name = app ?? AppReference(bundleID: "", name: terminal.deletingPathExtension().lastPathComponent)
            let outcome = await runner.start(item.id, text: text, in: folder, terminal: name, at: terminal, wait: Self.openLimit)
            return outcome != .opened && Task.isCancelled ? .cancelled : outcome
        }
    }

    private func launch(_ app: URL) async -> (Int32?, ItemOutcome) {
        var waited = 0.0
        switch await within(Self.openLimit, waited: &waited, { try await outside.apps.launch(app) }) {
        case .none: return (nil, Task.isCancelled ? .cancelled : .failed(.tooSlow))
        case .some(.failure): return (nil, .failed(.refused))
        case .some(.success(let pid)):
            while await !outside.apps.isReady(pid) {
                guard !Task.isCancelled else { return (pid, .cancelled) }
                guard waited < Self.openLimit else { return (pid, .failed(.tooSlow)) }
                guard await outside.apps.isRunning(pid) else { return (nil, .failed(.refused)) }
                await outside.clock.sleep(0.2)
                waited += 0.2
            }
            return (pid, .opened)
        }
    }

    private func attempt(_ work: @escaping @Sendable () async throws -> Void) async -> ItemOutcome {
        var waited = 0.0
        return switch await within(Self.openLimit, waited: &waited, work) {
        case .none: Task.isCancelled ? .cancelled : .failed(.tooSlow)
        case .some(.failure): .failed(.refused)
        case .some(.success): .opened
        }
    }

    /// macOS may never answer. nil after the limit; the work itself cannot be stopped and is left alone.
    private func within<T: Sendable>(
        _ limit: Double, waited: inout Double, _ work: @escaping @Sendable () async throws -> T
    ) async -> Result<T, Error>? {
        let box = Box<Result<T, Error>>()
        Task.detached { box.set(await Result { try await work() }) }
        while true {
            if let result = box.value { return result }
            guard waited < limit, !Task.isCancelled else { return nil }
            await outside.clock.sleep(0.1)
            waited += 0.1
        }
    }
}

private final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    var value: Value? { lock.withLock { stored } }
    func set(_ value: Value) { lock.withLock { stored = value } }
}

private extension Result where Failure == Error {
    init(_ work: () async throws -> Success) async {
        do { self = .success(try await work()) } catch { self = .failure(error) }
    }
}
