import AwetCore
import Foundation
import Observation

package struct StorageSources {
    package var disks: any DiskSource
    package var operations: any DiskOperating
    package var processes: any ProcessSource
    package var health: any HealthSource
    package var machine: any MachineSource
    package var holders: any HolderSource
    package var apps: any AppControl
    package var sleep: any SleepSource
    package var trim: any TrimSource
}

@MainActor @Observable
public final class LiveStorageService: StorageService {
    static let slowPace: Duration = .seconds(60)
    static let fastPace: Duration = .seconds(5)
    /// Trim of a large disk takes over a minute, so the log is read this long after a mount.
    static let trimDelay: TimeInterval = 300

    public private(set) var isOn: Bool
    public private(set) var hasRead = false
    public private(set) var disks: [StorageDisk] = []
    public private(set) var appsToday: [AppWrite] = []
    public private(set) var swapShare: SwapShare?
    public private(set) var history: [StorageDay] = []
    public let readsSystemProcesses = false
    public private(set) var ejectBeforeSleep: Bool
    public private(set) var ignoredApps: [AppWrite] = []
    public private(set) var ejection: Ejection?
    @ObservationIgnored public var onNotice: (@MainActor (StorageNotice) -> Void)?

    @ObservationIgnored private let sources: StorageSources
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: () -> Calendar
    @ObservationIgnored private var file: HistoryFile
    @ObservationIgnored private var ledger = Ledger()
    @ObservationIgnored private var rules: NoticeRules
    @ObservationIgnored private var processes = ProcessCounter()
    @ObservationIgnored private var countedDisks: Set<String> = []
    @ObservationIgnored private var lastSample: Date?
    @ObservationIgnored private var health: (read: Date, value: SSDHealth?)?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0
    /// Mount time of external disks, for the Trim log.
    @ObservationIgnored private var mounts: [String: Date] = [:]
    @ObservationIgnored private var trimChecked: Set<String> = []
    /// Reading the log takes long, so readings do not wait for it.
    @ObservationIgnored var trimTask: Task<Void, Never>?
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var pastRows: [String: [AppWrite]] = [:]
    /// Between attempts to mount after waking; a USB disk needs a moment to answer.
    @ObservationIgnored var retryDelay: Duration = .seconds(2)
    @ObservationIgnored private var unmountedForSleep: [VolumeSnapshot] = []
    @ObservationIgnored private var busyAtSleep: [(id: String, name: String)] = []
    /// False in tests, which call `read()` themselves.
    @ObservationIgnored private let runsLoop: Bool

    package init(
        sources: StorageSources, folder: URL, defaults: UserDefaults, runsLoop: Bool = true,
        now: @escaping () -> Date = { Date() }, calendar: @escaping () -> Calendar = { Calendar.autoupdatingCurrent }
    ) {
        self.sources = sources
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        self.runsLoop = runsLoop
        file = HistoryFile(folder: folder)
        rules = NoticeRules(defaults: defaults)
        isOn = defaults.object(forKey: "storage.on") as? Bool ?? true
        ejectBeforeSleep = defaults.bool(forKey: "storage.ejectBeforeSleep")
        ledger = file.load()
        publishIgnored()
        publishHistory()
        if isOn { start() }
    }

    // MARK: - On, off and pace

    public func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: "storage.on")
        if on {
            start()
        } else {
            loop?.cancel()
            loop = nil
            sources.disks.stop()
            sources.sleep.stop()
            flush()
            disks = []
            appsToday = []
            swapShare = nil
            hasRead = false
        }
    }

    /// Call before the app quits; otherwise up to 10 minutes of counting are read again next time.
    public func flush() {
        file.save(ledger, now: now(), force: true)
    }

    private func start() {
        processes = ProcessCounter()
        countedDisks = []
        lastSample = nil
        startedAt = now()
        sources.disks.start { [weak self] in self?.disksChanged() }
        sources.sleep.start(
            willSleep: { [weak self] in await self?.willSleep() },
            didWake: { [weak self] in await self?.didWake() })
        restartLoop()
    }

    private func restartLoop() {
        loop?.cancel()
        loop = nil
        guard runsLoop, isOn else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.read()
                guard let pace = self?.pace else { return }
                try? await Task.sleep(for: pace, tolerance: pace / 10)
            }
        }
    }

    var pace: Duration { watchers > 0 ? Self.fastPace : Self.slowPace }

    public func watch() -> AnyObject {
        watchers += 1
        if watchers == 1 { restartLoop() }
        return WatchToken { [weak self] in self?.watchers -= 1 }
    }

    // MARK: - Reading

    /// One reading of everything. Calls that overlap wait for the running one.
    func read() async {
        if let reading { return await reading.value }
        let task = Task { await readOnce() }
        reading = task
        await task.value
        reading = nil
    }

    private func readOnce() async {
        guard isOn else { return }
        let table = await sources.processes.sample()
        if health.map({ now().timeIntervalSince($0.read) >= 60 || now() < $0.read }) ?? true {
            let value = await sources.health.report().flatMap(SMARTReport.parse)
            health = (now(), value)
        }
        // Switched off while the readers were out.
        guard isOn else { return }
        let time = now()
        let calendar = calendar()
        let day = Ledger.key(time, calendar)
        let boot = sources.machine.boot()
        let snapshots = sources.disks.disks()

        var written: Int64 = 0
        for disk in snapshots {
            guard let counter = disk.counter else { continue }
            let first = countedDisks.insert(disk.id).inserted && lastSample == nil
            written += ledger.count(disk: disk.id, counter, boot: boot, now: time, calendar: calendar, firstOfRun: first)
        }

        let paired = processes.hasBaseline
        // Bytes gathered over more than the window say nothing about 10 minutes.
        let gap = lastSample.map { time.timeIntervalSince($0) > NoticeRules.unusualWindow } ?? false
        let apps = processes.count(table)
        if paired { ledger.days[day, default: Ledger.Day()].observed += written }
        for entry in apps {
            ledger.add(app: entry.app, bytes: entry.bytes, day: day)
            let ignored = ignoredStore[entry.app.id] != nil
            if !gap { post(rules.unusual(app: entry.app, bytes: entry.bytes, ignored: ignored, now: time)) }
        }
        lastSample = time
        ledger.prune(now: time, calendar: calendar)
        ledger.compact(before: day)

        if let counter = snapshots.first(where: \.isInternal)?.counter, let swapped = sources.machine.swappedBytes() {
            swapShare = SwapShare(swappedBytes: swapped, writtenBytes: counter.written, since: boot.date)
        } else {
            swapShare = nil
        }
        hasRead = true
        publish(snapshots, day: day)
        publishHistory()
        for disk in disks {
            post(rules.budget(disk: disk.id, name: disk.name, written: disk.writtenToday, budget: disk.dailyBudgetBytes, day: day))
            if let free = disk.freeBytes { post(rules.lowSpace(disk: disk.id, name: disk.name, free: free, total: disk.totalBytes)) }
        }
        checkTrim(snapshots, boot: boot)
        file.save(ledger, now: time)
    }

    private func disksChanged() {
        guard isOn else { return }
        let snapshots = sources.disks.disks()
        let present = Set(snapshots.map(\.id))
        for disk in snapshots where !disk.isInternal && disk.volumes.contains(where: { $0.mountPath != nil }) {
            if mounts[disk.id] == nil {
                // A disk already there when Awet started was mounted at boot, as far as anyone can tell.
                let atStart = !hasRead || now().timeIntervalSince(startedAt) < 10
                mounts[disk.id] = atStart ? sources.machine.boot().date : now()
                trimChecked.remove(disk.id)
            }
        }
        let mounted = Set(snapshots.filter { $0.volumes.contains { $0.mountPath != nil } }.map(\.id))
        mounts = mounts.filter { present.contains($0.key) && mounted.contains($0.key) }
        publish(snapshots, day: Ledger.key(now(), calendar()))
    }

    private func checkTrim(_ snapshots: [DiskSnapshot], boot: BootInfo) {
        let due = snapshots.compactMap { disk -> (DiskSnapshot, Date)? in
            guard !disk.isInternal, let mounted = mounts[disk.id], !trimChecked.contains(disk.id),
                now().timeIntervalSince(mounted) >= Self.trimDelay else { return nil }
            trimChecked.insert(disk.id)
            return (disk, mounted)
        }
        guard !due.isEmpty else { return }
        trimTask = Task { [weak self, trim = sources.trim] in
            for (disk, mounted) in due {
                let containers = disk.volumes.filter(\.isAPFS).map { TrimLog.container($0.bsdName) }
                guard !containers.isEmpty, let lines = await trim.lines(from: mounted - 60, to: mounted + 900) else { continue }
                // Disk numbers are handed out again, so a boot-time window only counts if it names this volume.
                if mounted == boot.date,
                    !lines.contains(where: { line in disk.volumes.contains { line.contains("mounting volume \($0.name),") } }) { continue }
                self?.learned(TrimLog.state(lines: lines, containers: containers), disk: disk.id)
            }
        }
    }

    private func learned(_ state: TrimState, disk: String) {
        guard isOn, state != .unknown else { return }
        ledger.trim[disk] = state
        publish(sources.disks.disks(), day: Ledger.key(now(), calendar()))
    }

    private func publish(_ snapshots: [DiskSnapshot], day: String) {
        let records = ledger.days[day]?.disks ?? [:]
        disks = (snapshots.filter(\.isInternal) + snapshots.filter { !$0.isInternal }).map { disk in
            let state: DiskHealth
            if disk.isInternal, let value = health?.value {
                state = .known(value)
            } else {
                state = disk.isUSB ? .unreadableOverUSB : .unreadable
            }
            return StorageDisk(
                id: disk.id, name: disk.name, isInternal: disk.isInternal, totalBytes: disk.totalBytes, freeBytes: disk.freeBytes,
                health: state, writtenToday: records[disk.id] ?? 0, dailyBudgetBytes: budget(disk.id),
                trim: disk.isInternal ? nil : ledger.trim[disk.id] ?? .unknown,
                isMounted: disk.volumes.isEmpty || disk.volumes.contains { $0.mountPath != nil })
        }
    }

    /// Past days do not change, so their rows are made once. Only today's apps are asked whether they run.
    private func publishHistory() {
        let calendar = calendar()
        let ignored = ignoredStore
        let today = Ledger.key(now(), calendar)
        func rows(_ day: String) -> [AppWrite] {
            if day != today, let made = pastRows[day] { return made }
            let made = ledger.apps(day: day).map { row in
                var row = row
                row.isIgnored = ignored[row.id] != nil
                row.canQuit = day == today && (row.bundleID.map(sources.apps.canQuit) ?? false)
                return row
            }
            pastRows[day] = day == today ? nil : made
            return made
        }
        history = ledger.days.keys.sorted().compactMap { key in
            guard let date = Ledger.date(key, calendar), let record = ledger.days[key] else { return nil }
            return StorageDay(date: date, disks: record.disks, apps: rows(key))
        }
        appsToday = rows(today)
    }

    private func post(_ notice: StorageNotice?) {
        if let notice { onNotice?(notice) }
    }

    // MARK: - Choices

    private func budget(_ disk: String) -> Int64? {
        (defaults.object(forKey: "storage.budget.\(disk)") as? NSNumber)?.int64Value
    }

    public func setDailyBudget(_ bytes: Int64?, disk: String) {
        if let bytes, bytes > 0 {
            defaults.set(NSNumber(value: bytes), forKey: "storage.budget.\(disk)")
        } else {
            defaults.removeObject(forKey: "storage.budget.\(disk)")
        }
        if let i = disks.firstIndex(where: { $0.id == disk }) { disks[i].dailyBudgetBytes = budget(disk) }
    }

    public func setEjectBeforeSleep(_ on: Bool) {
        ejectBeforeSleep = on
        defaults.set(on, forKey: "storage.ejectBeforeSleep")
    }

    /// Ignored app id to name.
    private var ignoredStore: [String: String] {
        defaults.dictionary(forKey: "storage.ignored") as? [String: String] ?? [:]
    }

    public func setIgnored(_ appID: String, _ ignored: Bool) {
        var store = ignoredStore
        store[appID] = ignored ? history.reversed().lazy.flatMap(\.apps).first { $0.id == appID }?.name ?? appID : nil
        defaults.set(store, forKey: "storage.ignored")
        publishIgnored()
        pastRows = [:]
        publishHistory()
    }

    private func publishIgnored() {
        ignoredApps = ignoredStore.map { AppWrite(id: $0.key, name: $0.value, bytes: 0, isIgnored: true) }.sorted { $0.name < $1.name }
    }

    public func quit(_ appID: String) -> Bool {
        let bundleID = appsToday.first { $0.id == appID }?.bundleID ?? holderBundleID(appID)
        guard let bundleID, sources.apps.canQuit(bundleID) else { return false }
        return sources.apps.quit(bundleID)
    }

    private func holderBundleID(_ appID: String) -> String? {
        guard case .inUse(let holders) = ejection?.state else { return nil }
        return holders.first { $0.id == appID }?.bundleID
    }

    // MARK: - Eject

    public func eject(_ diskID: String) async {
        guard ejection?.state != .working,
            let disk = sources.disks.disks().first(where: { $0.id == diskID && !$0.isInternal }) else { return }
        func finish(_ state: Ejection.State) {
            ejection = Ejection(diskID: disk.id, diskName: disk.name, state: state)
        }
        finish(.working)
        let holders = await holders(disk)
        if !holders.isEmpty { return finish(.inUse(holders)) }
        let result = await unmount(disk)
        if let reason = result.reason { return await refused(disk, reason, finish) }
        if let reason = await sources.operations.eject(disk.bsdName) {
            for name in result.done { _ = await sources.operations.mount(name) }
            return finish(.refused(reason))
        }
        finish(.ejected)
    }

    public func dismissEjection() { ejection = nil }

    private func refused(_ disk: DiskSnapshot, _ reason: String, _ finish: (Ejection.State) -> Void) async {
        // Something may have opened a file after the first look.
        let holders = await holders(disk)
        finish(holders.isEmpty ? .refused(reason) : .inUse(holders))
    }

    private func holders(_ disk: DiskSnapshot) async -> [DiskHolder] {
        let paths = disk.volumes.compactMap(\.mountPath)
        guard !paths.isEmpty else { return [] }
        return await sources.holders.holders(paths).map { app in
            DiskHolder(id: app.id, name: app.name, bundleID: app.bundleID, canQuit: app.bundleID.map(sources.apps.canQuit) ?? false)
        }
    }

    /// Unmounts every mounted volume. All or nothing: after a refusal the ones already off are mounted again.
    private func unmount(_ disk: DiskSnapshot) async -> (done: [String], reason: String?) {
        var done: [String] = []
        for volume in disk.volumes where volume.mountPath != nil {
            if let reason = await sources.operations.unmount(volume.bsdName) {
                for name in done { _ = await sources.operations.mount(name) }
                return ([], reason)
            }
            done.append(volume.bsdName)
        }
        return (done, nil)
    }

    // MARK: - Sleep

    /// May run twice without a wake between (dark wake), so it only ever adds to what waking has to undo.
    func willSleep() async {
        guard isOn, ejectBeforeSleep else { return }
        for disk in sources.disks.disks() where !disk.isInternal {
            var busy = await !holders(disk).isEmpty
            if !busy {
                let result = await unmount(disk)
                busy = result.reason != nil
                unmountedForSleep += disk.volumes.filter { volume in
                    result.done.contains(volume.bsdName) && !unmountedForSleep.contains { $0.isSameVolume(as: volume) }
                }
            }
            if busy, !busyAtSleep.contains(where: { $0.id == disk.id }) { busyAtSleep.append((disk.id, disk.name)) }
        }
    }

    func didWake() async {
        for disk in busyAtSleep {
            post(StorageNotice(
                kind: .keptMounted, subject: disk.id, title: t("%@ tetap terpasang", disk.name),
                body: t("Tadi pas mau tidur masih dipakai, jadi nggak dilepas.")))
        }
        busyAtSleep = []
        let volumes = unmountedForSleep
        unmountedForSleep = []
        for volume in volumes { await remount(volume) }
    }

    /// Where this volume is now. nil when it is gone, or when a copy of it makes that unsure.
    private func present(_ volume: VolumeSnapshot) -> (disk: DiskSnapshot, volume: VolumeSnapshot)? {
        let same = sources.disks.disks().filter { !$0.isInternal }.flatMap { disk in
            disk.volumes.filter { $0.isSameVolume(as: volume) }.map { (disk: disk, volume: $0) }
        }
        return same.count == 1 ? same[0] : same.first { $0.volume.bsdName == volume.bsdName }
    }

    private func remount(_ volume: VolumeSnapshot) async {
        var reason: String?
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: retryDelay) }
            // macOS may have given its BSD name to another disk meanwhile.
            guard let now = present(volume) else { continue }
            reason = await sources.operations.mount(now.volume.bsdName)
            if reason == nil { return }
        }
        // Unplugged while asleep: nothing to say.
        guard let reason, let disk = present(volume)?.disk else { return }
        post(StorageNotice(kind: .remountFailed, subject: disk.id, title: t("%@ belum terpasang lagi", disk.name), body: reason))
    }
}

/// Slows the readers down again when the screen lets go of it.
private final class WatchToken {
    private let release: @MainActor @Sendable () -> Void
    init(_ release: @escaping @MainActor @Sendable () -> Void) { self.release = release }
    deinit {
        let release = release
        Task { @MainActor in release() }
    }
}
