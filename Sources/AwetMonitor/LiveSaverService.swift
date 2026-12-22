import AwetCore
import Foundation
import Observation

/// Runs the listed apps in background mode while on battery, except the one in front.
///
/// A child born while its parent is slowed is born slowed and stays so when only the parent is restored,
/// so restoring always covers descendants and the rest of the app.
@MainActor
@Observable
public final class LiveSaverService: SaverService {
    private struct Stored: Codable {
        var bundleID: String
        var name: String
        var path: String?
        var isOn: Bool
    }

    static let lookInterval: TimeInterval = 30
    private static let key = "saver.apps"

    public private(set) var apps: [SaverApp] = []
    public private(set) var lastError: String?

    @ObservationIgnored private let mac: any SaverMac
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ledger: SaverLedger
    @ObservationIgnored private var held: [SaverLedger.Entry]
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var powerToken: AnyObject?
    @ObservationIgnored private var appsToken: AnyObject?
    @ObservationIgnored private var lookToken: AnyObject?

    /// - Parameter folder: where the slowed processes are noted.
    public convenience init(folder: URL) {
        self.init(folder: folder, defaults: .standard, mac: LiveSaverMac())
    }

    init(folder: URL, defaults: UserDefaults, mac: any SaverMac) {
        self.mac = mac
        self.defaults = defaults
        ledger = SaverLedger(file: folder.appendingPathComponent("saver-slowed.json"))
        held = ledger.load()
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Stored].self, from: $0) } ?? []
        apps = stored.map {
            SaverApp(bundleID: $0.bundleID, name: $0.name, url: $0.path.map { URL(fileURLWithPath: $0) }, isOn: $0.isOn)
        }
    }

    /// Puts back what a previous run left slowed, then begins.
    public func start() {
        release(keeping: [], in: held.isEmpty ? [] : mac.processes())
        isStarted = true
        arm()
    }

    /// Everything runs normally again before this returns.
    public func stop() {
        isStarted = false
        arm()
    }

    public func add(_ choice: SaverChoice) {
        guard !apps.contains(where: { $0.bundleID == choice.bundleID }),
              !SaverFamily.isForbidden(bundleID: choice.bundleID, path: choice.url?.path ?? "")
        else { return }
        apps.append(SaverApp(bundleID: choice.bundleID, name: choice.name, url: choice.url, isRunning: choice.isRunning))
        changed()
    }

    public func set(_ bundleID: String, on: Bool) {
        guard let index = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        apps[index].isOn = on
        changed()
    }

    public func remove(_ bundleID: String) {
        apps.removeAll { $0.bundleID == bundleID }
        changed()
    }

    public func refresh() async {
        let running = mac.runningApps()
        markRunning(running)
        guard apps.contains(where: \.isRunning) else { return }
        let processes = mac.processes()
        let families = Dictionary(uniqueKeysWithValues: apps.map { app in
            (app.bundleID, running.filter { $0.bundleID == app.bundleID }.reduce(into: Set<Int32>()) {
                $0.formUnion(family($1, running, processes))
            })
        })
        let before = families.mapValues { pids in pids.reduce(0) { $0 + mac.cpuSeconds(of: $1) } }
        let from = ContinuousClock.now
        try? await Task.sleep(for: .seconds(1))
        let passed = (ContinuousClock.now - from) / .seconds(1)
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        guard passed > 0, !Task.isCancelled else { return }
        for index in apps.indices {
            let id = apps[index].bundleID
            let now = (families[id] ?? []).reduce(0) { $0 + mac.cpuSeconds(of: $1) }
            apps[index].cpu = min(1, max(0, (now - (before[id] ?? 0)) / passed / cores))
        }
    }

    public func choices() async -> [SaverChoice] {
        let running = mac.runningApps()
        let installed = await mac.installedApps()
        var seen = Set(apps.map(\.bundleID))
        func take(_ list: [SaverRunningApp], isRunning: Bool) -> [SaverChoice] {
            list.filter { !SaverFamily.isForbidden(bundleID: $0.bundleID, path: $0.path) && seen.insert($0.bundleID).inserted }
                .map { SaverChoice(bundleID: $0.bundleID, name: $0.name, url: URL(fileURLWithPath: $0.path), isRunning: isRunning) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return take(running.filter { $0.isRegular && $0.pid != mac.ownPID }, isRunning: true) + take(installed, isRunning: false)
    }

    // MARK: engine

    private func changed() {
        let stored = apps.map { Stored(bundleID: $0.bundleID, name: $0.name, path: $0.url?.path, isOn: $0.isOn) }
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.key) }
        markRunning(mac.runningApps())
        arm()
    }

    /// Watches only what can matter now: nothing with no app switched on, only the charger while on it.
    private func arm() {
        let wanted = isStarted && apps.contains(where: \.isOn)
        if !wanted {
            powerToken = nil
        } else if powerToken == nil {
            powerToken = mac.watchPower { [weak self] in self?.arm() }
        }
        if !(wanted && mac.onBattery()) {
            appsToken = nil
        } else if appsToken == nil {
            appsToken = mac.watchApps { [weak self] in self?.apply() }
        }
        apply()
    }

    private func apply() {
        let on = Set(apps.filter(\.isOn).map(\.bundleID))
        let isSaving = isStarted && !on.isEmpty && mac.onBattery()
        guard isSaving || !held.isEmpty else {
            lookToken = nil
            return
        }
        let processes = mac.processes()
        var wanted: [Int32: SaverRunningApp] = [:]
        var anyRuns = false
        if isSaving {
            let running = mac.runningApps()
            markRunning(running)
            let front = mac.frontApp()
            for app in running where on.contains(app.bundleID) && !SaverFamily.isForbidden(bundleID: app.bundleID, path: app.path) {
                anyRuns = true
                for pid in family(app, running, processes) { wanted[pid] = app }
            }
            // The user never feels the app they use, and Awet is never slowed.
            if let front {
                for app in running where app.bundleID == front.bundleID {
                    for pid in family(app, running, processes) { wanted[pid] = nil }
                }
                for pid in family(front, running, processes) { wanted[pid] = nil }
            }
            for pid in SaverFamily.withDescendants([mac.ownPID], in: processes) { wanted[pid] = nil }
        }
        let touchable = processes.filter { isTouchable($0) && wanted[$0.pid] != nil }
        release(keeping: Set(touchable.map(\.pid)), in: processes)
        slow(touchable, apps: wanted)
        if !anyRuns {
            lookToken = nil
        } else if lookToken == nil {
            lookToken = mac.every(Self.lookInterval) { [weak self] in self?.apply() }
        }
    }

    private func slow(_ processes: [SaverProcess], apps owners: [Int32: SaverRunningApp]) {
        let new = processes.filter { process in !held.contains { $0.pid == process.pid && $0.start == process.start } }
        guard !new.isEmpty else { return }
        let entries = new.compactMap { process in
            owners[process.pid].map { SaverLedger.Entry(pid: process.pid, start: process.start, bundleID: $0.bundleID, appPath: $0.path) }
        }
        // Noted first: a crash between the two must not leave a process nobody knows about.
        do { try ledger.save(held + entries) } catch {
            lastError = t("Nggak bisa nyatet app yang diperlambat, jadi nggak jadi diperlambat.")
            return
        }
        lastError = nil
        held += entries
        var refused: [SaverLedger.Entry] = []
        for entry in entries where mac.startTime(of: entry.pid) != entry.start || !mac.setBackground(entry.pid, true) {
            refused.append(entry)
        }
        guard !refused.isEmpty else { return }
        held.removeAll { refused.contains($0) }
        try? ledger.save(held)
    }

    /// Restores every noted process not in `keeping`, with everything it started and the rest of its app.
    private func release(keeping: Set<Int32>, in processes: [SaverProcess]) {
        guard !held.isEmpty else { return }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        // A number that now belongs to another process is forgotten, never touched.
        let alive = held.filter { byPID[$0.pid]?.start == $0.start }
        var pids = SaverFamily.withDescendants(Set(alive.map(\.pid)), in: processes)
        for path in Set(held.map(\.appPath)) {
            pids.formUnion(SaverFamily.members(bundlePath: path, mainPID: nil, others: [], in: processes))
        }
        var stuck = Set<Int32>()
        for pid in pids.subtracting(keeping) {
            guard let process = byPID[pid], isTouchable(process), mac.startTime(of: pid) == process.start else { continue }
            if !mac.setBackground(pid, false), mac.startTime(of: pid) == process.start { stuck.insert(pid) }
        }
        let kept = alive.filter { keeping.contains($0.pid) || stuck.contains($0.pid) }
        guard kept != held else { return }
        held = kept
        try? ledger.save(held)
    }

    private func family(_ app: SaverRunningApp, _ running: [SaverRunningApp], _ processes: [SaverProcess]) -> Set<Int32> {
        let others = running.filter { $0.bundleID != app.bundleID && ($0.isRegular || $0.pid == mac.ownPID) }
        return SaverFamily.members(bundlePath: app.path, mainPID: app.pid, others: others, in: processes)
    }

    private func isTouchable(_ process: SaverProcess) -> Bool {
        process.pid > 1 && process.pid != mac.ownPID && process.uid == mac.ownUID && !SaverFamily.isSystem(path: process.path)
    }

    private func markRunning(_ running: [SaverRunningApp]) {
        let ids = Set(running.map(\.bundleID))
        for index in apps.indices {
            let isRunning = ids.contains(apps[index].bundleID)
            if apps[index].isRunning != isRunning { apps[index].isRunning = isRunning }
            if !isRunning, apps[index].cpu != 0 { apps[index].cpu = 0 }
        }
    }
}
