import AwetCore
import Darwin
import Foundation
import Observation

/// Public cleanup service on top of the scan and clean engines.
/// It maps the engine categories into the eight `JunkKind` tiles, adds the newer
/// cache places, and keeps the engine's allow-list and protection checks.
@MainActor
@Observable
public final class LiveCleanupService: CleanupService {
    public var disk: DiskSpace
    /// Always one group per `JunkKind`, in screen order.
    public var groups: [JunkGroup]
    public var isScanning = false
    public var isCleaning = false
    public var lastScan: Date?
    public var hasDiskAccess: Bool
    public var history: [CleanRecord]
    public var excludedPaths: [String]
    public private(set) var projectFolders: [ProjectFolder] = []
    public var schedule: CleanSchedule
    public private(set) var lastScheduledClean: ScheduledClean?
    public private(set) var trash: TrashContent?

    private let home: URL
    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let now: () -> Date
    private let hasDiskAccessProvider: () -> Bool
    private let openSettings: () -> Void
    private let diskProvider: () -> DiskSpace
    private let scanEngine: ScanEngine
    private let cleaningEngine: CleaningEngine
    private let varFolderRoots: [URL]
    private let tmpRoots: [String]
    private let runningIdentifiersProvider: @MainActor () async -> Set<String>
    private let cleanupLog: CleanupLog
    private let engineCategories: Set<CleaningCategory>
    private let beforeGroup: (@Sendable (JunkKind) async -> Void)?
    private let trashOperation: (URL) throws -> String?
    private let schedulePollInterval: Duration
    private let openFiles: @Sendable () -> OpenFiles
    private let quietTime: TimeInterval
    private let homebrew: HomebrewVersions?
    private let unavailableSimulators: @Sendable () -> String?
    private let trashReader: @Sendable () -> TrashReader
    /// What `trash` counted. `emptyTrash` takes nothing that is not in here.
    private var trashEntries: [TrashReader.Entry] = []
    private let historyStore: CleanRecordStore

    private var scanTask: Task<Void, Never>?
    private var scanGeneration = UUID()
    private var stoppedGeneration: UUID?
    /// What the last scan found. `clean` takes nothing that is not in here.
    private var found: [String: FoundItem] = [:]
    private var cleanTask: Task<CleanResult, Never>?
    /// The history record and weight of each file this session put in the Trash.
    private var trashRecords: [URL: (record: UUID, bytes: Int64)] = [:]
    private let scheduleStore: CleanScheduleStore
    private var scheduleTask: Task<Void, Never>?

    private static let defaultCategories: Set<CleaningCategory> = [
        .systemJunk, .userCache, .aiApps, .mailAttachments, .largeFiles,
        .installers, .xcodeJunk, .brewCache, .nodeCache, .dockerCache,
    ]

    public convenience init() {
        self.init(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current,
        varFolderRoots: [URL]? = nil,
        systemScanPaths: [String]? = nil,
        tmpRoots: [String]? = nil,
        engineCategories: Set<CleaningCategory>? = nil,
        projectFolders: [URL]? = nil,
        historyFileURL: URL? = nil,
        hasDiskAccess: @escaping () -> Bool = { FullDiskAccessManager.shared.hasFullDiskAccess },
        openDiskAccessSettings: @escaping () -> Void = { FullDiskAccessManager.shared.openFullDiskAccessSettings() },
        diskProvider: @escaping () -> DiskSpace = {
            let info = ScanEngine.readDiskInfo()
            return DiskSpace(totalBytes: info.totalSpace, freeBytes: info.freeSpace)
        },
        runningIdentifiers: @escaping @MainActor () async -> Set<String> = { await RunningApps.currentIdentifiers() },
        isAppRunning: @escaping (String) -> Bool = { bundleID in
            RunningAppGuard.systemIsRunning(bundleIdentifier: bundleID, appURL: nil)
        },
        trashOperation: @escaping (URL) throws -> String? = systemTrashItem,
        beforeGroup: (@Sendable (JunkKind) async -> Void)? = nil,
        schedulePollInterval: Duration = .seconds(300),
        openFiles: @escaping @Sendable () -> OpenFiles = { OpenFiles.read() },
        quietTime: TimeInterval = UseCheck.quietTime,
        homebrew: HomebrewVersions? = nil,
        unavailableSimulators: @escaping @Sendable () -> String? = NewJunkScanner.askSimctl
    ) {
        let canonicalHome = XcodeBuildMCPDerivedDataSupport.canonicalHomeDirectory(homeDirectory)
        let roots = varFolderRoots ?? VarFolderPolicy.defaultRoots
        let temporaryRoots = tmpRoots ?? TmpJunkPolicy.roots
        let cleanupLog = CleanupLog(
            fileURL: canonicalHome.appendingPathComponent("Library/Logs/Awet/cleanup.log"),
            clock: now
        )
        let scanEngine = ScanEngine(
            homeDirectory: canonicalHome,
            tmpRoots: temporaryRoots,
            systemRoots: systemScanPaths,
            now: now,
            isAppRunning: isAppRunning
        )
        let cleaningEngine = CleaningEngine(
            cleanupLog: cleanupLog,
            homeDirectory: canonicalHome,
            isAppRunning: isAppRunning,
            trashOperation: trashOperation,
            varFolderRoots: roots,
            exclusions: { CleanupExclusions.paths(in: defaults) }
        )
        self.cleanupLog = cleanupLog
        self.home = canonicalHome
        self.fileManager = fileManager
        self.defaults = defaults
        self.now = now
        self.hasDiskAccessProvider = hasDiskAccess
        self.openSettings = openDiskAccessSettings
        self.diskProvider = diskProvider
        self.scanEngine = scanEngine
        self.cleaningEngine = cleaningEngine
        self.varFolderRoots = roots
        self.tmpRoots = temporaryRoots
        self.engineCategories = engineCategories ?? Self.defaultCategories
        self.runningIdentifiersProvider = runningIdentifiers
        self.beforeGroup = beforeGroup
        self.trashOperation = trashOperation
        self.schedulePollInterval = schedulePollInterval
        self.openFiles = openFiles
        self.quietTime = quietTime
        self.homebrew = homebrew ?? HomebrewVersions.installed(home: canonicalHome)
        self.unavailableSimulators = unavailableSimulators
        self.trashReader = { TrashReader(folders: TrashReader.folders(home: canonicalHome)) }
        if let projectFolders { ProjectFolders.save(projectFolders, in: defaults) }
        let store = CleanRecordStore(fileURL: historyFileURL ?? CleanRecordStore.fileURL(home: canonicalHome))
        self.historyStore = store
        self.history = store.load()
        self.excludedPaths = CleanupExclusions.paths(in: defaults)
        let scheduleStore = CleanScheduleStore(defaults: defaults, calendar: calendar)
        self.scheduleStore = scheduleStore
        self.schedule = scheduleStore.load(now: now())
        self.hasDiskAccess = hasDiskAccess()
        self.disk = diskProvider()
        self.groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        refreshProjectFolders()
        restartScheduleLoop()
    }

    // MARK: - Scan

    private enum ScanEnd { case completed, stopped, replaced, noDiskAccess }

    public func scan() async {
        _ = await runScan()
    }

    private func runScan(_ kinds: [JunkKind] = JunkKind.allCases) async -> ScanEnd {
        scanTask?.cancel()
        let generation = UUID()
        scanGeneration = generation
        isScanning = kinds != [.project]
        for index in groups.indices where kinds.contains(groups[index].kind) { groups[index] = JunkGroup(kind: groups[index].kind) }
        found = found.filter { !kinds.contains($0.value.kind) }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performScan(kinds, generation: generation)
        }
        scanTask = task
        await task.value
        if stoppedGeneration == generation { return .stopped }
        guard scanGeneration == generation else { return .replaced }
        scanTask = nil
        return hasDiskAccess ? .completed : .noDiskAccess
    }

    public func cancelScan() {
        guard let scanTask else { return }
        scanTask.cancel()
        self.scanTask = nil
        stoppedGeneration = scanGeneration
        scanGeneration = UUID()
        isScanning = false
        for index in groups.indices where groups[index].state == .scanning {
            groups[index].state = .waiting
        }
    }

    private func performScan(_ kinds: [JunkKind], generation: UUID) async {
        refreshDiskAccess()
        refreshLists()
        guard hasDiskAccess else {
            for index in groups.indices { groups[index].state = .needsDiskAccess }
            isScanning = false
            return
        }
        let scanner = JunkScanner(
            home: home, engine: scanEngine, engineCategories: engineCategories, varFolderRoots: varFolderRoots,
            tmpRoots: tmpRoots, projectRoots: projectRoots, excludedPaths: excludedPaths, cleanupLog: cleanupLog, now: now(),
            homebrew: homebrew, unavailableSimulators: unavailableSimulators
        )
        // Read before anything is measured, and once for the whole scan.
        let openFiles = openFiles, started = now(), quietTime = quietTime
        let use = await runDetached { UseCheck(files: openFiles(), now: started, quietFor: quietTime) }
        // Project folders hold millions of files and are often on another disk, so the rest does not wait for them.
        async let projects: Void = scan(kinds.filter { $0 == .project }, with: scanner, use, generation: generation)
        if kinds != [.project] {
            await scan(kinds.filter { $0 != .project }, with: scanner, use, generation: generation)
            if scanGeneration == generation {
                lastScan = now()
                isScanning = false
                refreshDisk()
                await refreshTrash()
            }
        }
        await projects
    }

    private func scan(_ kinds: [JunkKind], with scanner: JunkScanner, _ use: UseCheck, generation: UUID) async {
        for kind in kinds {
            guard scanGeneration == generation, let index = groups.firstIndex(where: { $0.kind == kind }) else { return }
            groups[index].state = .scanning
            if let beforeGroup { await beforeGroup(kind) }
            guard scanGeneration == generation else { return }

            let output = await runDetached { await scanner.scan(kind) }
            let running = RunningApps(await runningIdentifiersProvider())
            guard scanGeneration == generation else { return }
            let entries = output
                .filter { !isExcluded($0.item) }
                .map { $0.waiting(for: running, use, home: home) }
            for entry in entries { found[entry.item.id] = entry }
            let items = entries.map(\.item).sorted { (left: JunkItem, right: JunkItem) -> Bool in
                left.bytes == right.bytes ? left.name < right.name : left.bytes > right.bytes
            }
            groups[index] = JunkGroup(kind: kind, state: .ready, items: items)
        }
    }

    private func isExcluded(_ item: JunkItem) -> Bool {
        item.paths.contains { CleanupExclusions.excludes($0.path, paths: excludedPaths) }
    }

    // MARK: - Clean

    public func clean(_ items: [JunkItem]) async -> CleanResult {
        await clean(items, isUnattended: false)
    }

    /// One at a time: a second request waits for the first.
    private func clean(_ items: [JunkItem], isUnattended: Bool) async -> CleanResult {
        guard !items.isEmpty else { return CleanResult() }
        return await inTurn { await self.performClean(items, isUnattended: isUnattended) }
    }

    private func inTurn(_ work: @escaping @MainActor () async -> CleanResult) async -> CleanResult {
        let previous = cleanTask
        isCleaning = true
        let task = Task { @MainActor in
            _ = await previous?.value
            return await work()
        }
        cleanTask = task
        let result = await task.value
        if cleanTask == task {
            cleanTask = nil
            isCleaning = false
        }
        return result
    }

    private func performClean(_ items: [JunkItem], isUnattended: Bool) async -> CleanResult {
        refreshLists()
        var entries: [FoundItem] = []
        var refused: [CleanResult.Failure] = []
        for item in items {
            if let entry = found[item.id], entry.item.paths == item.paths {
                entries.append(entry)
            } else {
                refused.append(.init(path: item.paths.first?.path ?? item.id, reason: CleanRefusal.notInLastScan.text))
            }
        }
        let provider = runningIdentifiersProvider
        let cleaner = JunkCleaner(
            home: home, engine: cleaningEngine, projectRoots: projectRoots, excludedPaths: excludedPaths,
            cleanupLog: cleanupLog, trash: trashOperation, isUnattended: isUnattended,
            runningApps: { RunningApps(await provider()) }, openFiles: openFiles, quietTime: quietTime
        )
        let outcome = await cleaner.clean(entries)
        forget(outcome.gone, shrunk: outcome.shrunk)
        remember(outcome)
        refreshDisk()
        var result = outcome.result
        result.failures = refused + result.failures
        return result
    }

    private func forget(_ gone: Set<String>, shrunk: [FoundItem]) {
        for id in gone { found[id] = nil }
        for entry in shrunk { found[entry.item.id] = entry }
        for index in groups.indices {
            groups[index].items.removeAll { gone.contains($0.id) }
            for entry in shrunk {
                guard let position = groups[index].items.firstIndex(where: { $0.id == entry.item.id }) else { continue }
                groups[index].items[position] = entry.item
            }
        }
    }

    private func remember(_ outcome: JunkCleaner.Outcome) {
        guard outcome.result.freedBytes > 0 || outcome.result.trashedBytes > 0 else { return }
        let record = CleanRecord(
            date: now(), title: t("Bersihkan"),
            freedBytes: outcome.result.freedBytes, trashedBytes: outcome.result.trashedBytes
        )
        history = historyStore.append(record)
        for (url, bytes) in outcome.trashedSizes { trashRecords[url] = (record.id, bytes) }
    }

    // MARK: - Put back

    public func putBack(_ result: CleanResult) async -> CleanResult {
        var failures: [CleanResult.Failure] = []
        var remaining: [URL: URL] = [:]
        let pairs = result.trashed.sorted { $0.key.path < $1.key.path }
        for (original, trashed) in pairs {
            let originalPath = original.path
            if Self.entryExists(atPath: originalPath) {
                failures.append(.init(path: originalPath, reason: t("File di lokasi aslinya sudah ada, jadi nggak ditimpa.")))
                remaining[original] = trashed
                continue
            }
            guard fileManager.fileExists(atPath: trashed.path) else {
                failures.append(.init(path: originalPath, reason: t("Udah nggak ada di Tong Sampah.")))
                remaining[original] = trashed
                continue
            }
            do {
                try fileManager.createDirectory(
                    at: original.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if Self.entryExists(atPath: originalPath) {
                    failures.append(.init(path: originalPath, reason: t("File di lokasi aslinya sudah ada, jadi nggak ditimpa.")))
                    remaining[original] = trashed
                    continue
                }
                try fileManager.moveItem(at: trashed, to: original)
                if let trashed = trashRecords.removeValue(forKey: original) {
                    history = historyStore.takeBack(trashed.bytes, from: trashed.record)
                }
            } catch {
                failures.append(.init(
                    path: originalPath,
                    reason: t("Gagal dikembalikan: %@", error.localizedDescription)
                ))
                remaining[original] = trashed
            }
        }
        return CleanResult(failures: failures, trashed: remaining)
    }

    private static func entryExists(atPath path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    // MARK: - Exclusions, permission, disk

    public func exclude(_ path: String) {
        CleanupExclusions.add(path, in: defaults)
        excludedPaths = CleanupExclusions.paths(in: defaults)
        drop(isExcluded)
    }

    public func include(_ path: String) {
        CleanupExclusions.remove(path, in: defaults)
        excludedPaths = CleanupExclusions.paths(in: defaults)
    }

    // MARK: - Project folders

    private var projectRoots: [URL] { ProjectFolders.load(defaults: defaults, home: home, fileManager: fileManager) }

    public func addProjectFolder(_ url: URL) -> ProjectFolderAnswer {
        guard url.isFileURL, !ProjectFolders.isTooBroad(url, home: home) else { return .tooBroad }
        let known = projectRoots
        let next = ProjectFolders.normalized(known + [url])
        guard next != known else { return .alreadyListed }
        ProjectFolders.save(next, in: defaults)
        refreshProjectFolders()
        guard isScanning || lastScan != nil, !isCleaning, hasDiskAccess else { return .added }
        Task {
            // What is still being looked for by now starts over together with the projects.
            let unfinished = isScanning ? groups.filter { $0.state != .ready }.map(\.kind) : []
            _ = await runScan(JunkKind.allCases.filter { $0 == .project || unfinished.contains($0) })
        }
        return .added
    }

    public func removeProjectFolder(_ path: String) {
        ProjectFolders.save(projectRoots.filter { $0.path != path }, in: defaults)
        refreshProjectFolders()
        drop { item in found[item.id]?.kind == .project && item.paths.contains { $0.path.hasPrefix(path + "/") } }
    }

    /// Takes items off the list without touching their files.
    private func drop(_ isGone: (JunkItem) -> Bool) {
        let gone = Set(found.values.map(\.item).filter(isGone).map(\.id))
        if !gone.isEmpty { forget(gone, shrunk: []) }
    }

    private func refreshProjectFolders() {
        let folders = projectRoots.map { ProjectFolder(path: $0.path, isReachable: fileManager.fileExists(atPath: $0.path)) }
        if folders != projectFolders { projectFolders = folders }
    }

    public func openDiskAccessSettings() {
        openSettings()
    }

    /// Called whenever a screen appears, so it also picks up what the
    /// duplicates page wrote to the shared history.
    public func refreshDiskAccess() {
        hasDiskAccess = hasDiskAccessProvider()
        let saved = historyStore.load()
        if saved != history { history = saved }
        refreshProjectFolders()
    }

    private func refreshLists() {
        excludedPaths = CleanupExclusions.paths(in: defaults)
        history = historyStore.load()
        refreshProjectFolders()
    }

    public func refreshDisk() {
        let space = diskProvider()
        if space != disk { disk = space }
    }

    // MARK: - Trash

    public func refreshTrash() async {
        let reader = trashReader
        // A full Trash takes a while to measure.
        let entries = await runDetached { reader().read() }
        trashEntries = entries ?? []
        trash = entries.map { TrashContent(bytes: $0.reduce(0) { $0.saturatedSum($1.bytes) }, count: $0.count) }
    }

    /// Waits for a clean that is still running, which may be moving things into the Trash.
    public func emptyTrash() async -> CleanResult {
        let entries = trashEntries
        guard !entries.isEmpty else { return CleanResult() }
        return await inTurn { [self] in
            let reader = trashReader, openFiles = openFiles
            let result = await runDetached { reader().delete(entries, use: openFiles()) }
            if result.freedBytes > 0 {
                history = historyStore.append(
                    CleanRecord(date: now(), title: t("Kosongkan Tong Sampah"), freedBytes: result.freedBytes, trashedBytes: 0))
            }
            await refreshTrash()
            refreshDisk()
            return result
        }
    }

    // MARK: - Weekly schedule

    public func setSchedule(_ schedule: CleanSchedule) {
        self.schedule = scheduleStore.save(schedule, now: now())
        restartScheduleLoop()
    }

    /// Runs the scheduled clean when the next weekly slot has passed. Returns
    /// true when the slot is used up. Busy or without access it is not: the
    /// loop asks again. Also called by the background loop, which needs no
    /// window or run loop on the main thread.
    @discardableResult
    func runScheduledCleanIfDue() async -> Bool {
        guard schedule.enabled, scheduleStore.isDue(schedule, now: now()) else { return false }
        guard !isScanning, !isCleaning, hasDiskAccessProvider() else { return false }
        switch await runScan() {
        case .replaced, .noDiskAccess:
            return false
        case .stopped:
            // The user said stop; asking again in a few minutes would ignore that.
            scheduleStore.markUsed(now: now())
            return true
        case .completed:
            // The scan takes a while; the user may have switched the clean off or moved it meanwhile.
            guard schedule.enabled, scheduleStore.isDue(schedule, now: now()) else { return false }
            scheduleStore.markUsed(now: now())
            let result = await clean(sweepableJunk, isUnattended: true)
            lastScheduledClean = ScheduledClean(
                date: now(), freedBytes: result.freedBytes, trashedBytes: result.trashedBytes, failures: result.failures.count)
            return true
        }
    }

    private func restartScheduleLoop() {
        scheduleTask?.cancel()
        scheduleTask = nil
        guard schedule.enabled else { return }
        let interval = schedulePollInterval
        scheduleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval, tolerance: interval / 5)
                if Task.isCancelled { return }
                guard let self, self.schedule.enabled else { return }
                await self.runScheduledCleanIfDue()
            }
        }
    }
}
