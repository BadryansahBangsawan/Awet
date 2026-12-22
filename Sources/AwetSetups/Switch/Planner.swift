import AwetCore
import Foundation

struct Planner: Sendable {
    let outside: Outside
    let runner: CommandRunner
    private var resolver: Resolver { Resolver(outside: outside) }

    /// Never closed: Finder, Awet, apps without a Dock icon, and what the user keeps.
    static func mayClose(_ running: RunningApp, own: String, kept: [AppReference]) -> Bool {
        let id = running.app.bundleID.lowercased()
        return running.hasDockIcon && !id.isEmpty && id != "com.apple.finder" && id != own.lowercased() && !kept.contains { $0.isSameApp(as: running.app) }
    }

    func plan(_ setup: WorkSetup, only: Set<UUID>?, kept: [AppReference], pages: [UUID: Int32]) async -> SwitchPlan {
        let running = await outside.apps.running()
        var opens: [SwitchPlan.Opening] = [], needed: [AppReference] = []
        for item in setup.items {
            let found = await resolver.find(item.content)
            if case .target(_, let app?) = found { needed.append(app) }
            guard only?.contains(item.id) ?? true else { continue }
            let state: SwitchPlan.Opening.State = switch found {
            case .missing(let reason): .missing(reason)
            case .badAddress: .willOpen
            case .target(let target, let app): await isOpen(item.id, target, app: app, running: running, pages: pages) ? .alreadyOpen : .willOpen
            }
            opens.append(SwitchPlan.Opening(item: item, state: state))
        }
        var plan = SwitchPlan(setup: setup, opens: opens)
        if setup.origin == .file(approved: false) {
            let code = opens.map(\.item).filter(\.content.runsCode)
            if !code.isEmpty { plan.questions.append(.runsCode(code)) }
        }
        guard only == nil, setup.closesOthers else { return plan }
        var seen = Set<String>()
        let others = running.filter { other in
            Self.mayClose(other, own: outside.ownBundleID, kept: kept) && !needed.contains { $0.isSameApp(as: other.app) }
        }
        let work = await work(in: others)
        for app in others.map(\.app) where seen.insert(app.bundleID.lowercased()).inserted {
            guard let found = work[app.bundleID.lowercased()], !found.isIdle else { plan.closes.append(app); continue }
            plan.questions.append(.runningWork(app, found.jobs))
        }
        return plan
    }

    /// By lowercase bundle id, because one app can run twice.
    func work(in apps: [RunningApp]) async -> [String: RunningWork] {
        guard !apps.isEmpty else { return [:] }
        let usual = await outside.apps.defaultApp(for: .terminal)
        let terminal = if let usual { await outside.apps.describe(usual) } else { AppReference?.none }
        var found: [String: RunningWork] = [:]
        // A loop in a shell has moments between two programs, so look twice.
        for look in 0..<2 {
            if look > 0 { await outside.clock.sleep(0.15) }
            let processes = await outside.processes.processes()
            for app in apps {
                let one = RunningWork.inspect(app, isTerminal: terminal?.isSameApp(as: app.app) ?? false, processes: processes)
                var all = found[app.app.bundleID.lowercased()] ?? RunningWork()
                all.jobs += one.jobs.filter { job in !all.jobs.contains { $0.id == job.id } }
                all.unsure = all.unsure || one.unsure
                found[app.app.bundleID.lowercased()] = all
            }
        }
        return found
    }

    func isOpen(_ id: UUID, _ target: Resolver.Target, app: AppReference?, running: [RunningApp], pages: [UUID: Int32]) async -> Bool {
        let process = app.flatMap { app in running.first { $0.app.isSameApp(as: app) } }
        switch target {
        case .app: return process != nil
        // Its app brings an open document or folder forward by itself.
        case .document: return false
        case .command: return runner.isRunning(id)
        case .page(let url, _):
            guard let process else { return false }
            if let tabs = await outside.pages.tabs(of: process.app, asking: false) {
                return tabs.contains { Resolver.isSamePage($0, url.absoluteString) }
            }
            // Without a look inside: this browser already got the page for this setup.
            return pages[id] == process.pid
        }
    }
}
