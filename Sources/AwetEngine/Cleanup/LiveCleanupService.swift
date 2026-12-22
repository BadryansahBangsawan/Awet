import AwetCore
import Darwin
import Foundation
import Observation

/// Public cleanup service on top of the existing Sift scan and clean engines.
/// It maps the old categories into the eight `JunkKind` tiles, adds the newer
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
    public var schedule: CleanSchedule

    private let home: URL
    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: Calendar
    private let hasDiskAccessProvider: () -> Bool
    private let openSettings: () -> Void
    private let diskProvider: () -> DiskSpace
    private let scanEngine: ScanEngine
    private let cleaningEngine: CleaningEngine
    private let varFolderRoots: [URL]
    private let projectFoldersProvider: () -> [URL]
    private let runningIdentifiersProvider: () -> Set<String>
    private let legacyCategories: Set<CleaningCategory>
    private let beforeGroup: (@Sendable (JunkKind) async -> Void)?
    private let trashOperation: (URL) throws -> String?
    private let schedulePollInterval: Duration
    private let historyStore: CleanRecordStore

    private var scanTask: Task<Void, Never>?
    private var scanGeneration = UUID()
    private var scannedCleanables: [String: CleanableItem] = [:]
    private var scannedProjectArtifacts: [String: ProjectArtifact] = [:]
    private var scannedBackups: [String: DeviceBackup] = [:]
    private var scheduleTask: Task<Void, Never>?
    private var scheduleAnchor: Date
    private var scheduleLastRun: Date?

    static let scheduleDefaultsKey = "awet.cleanup.schedule"

    private static let defaultLegacyCategories: Set<CleaningCategory> = [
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
        legacyCategories: Set<CleaningCategory>? = nil,
        projectFolders: [URL]? = nil,
        historyFileURL: URL? = nil,
        hasDiskAccess: @escaping () -> Bool = { FullDiskAccessManager.shared.hasFullDiskAccess },
        openDiskAccessSettings: @escaping () -> Void = { FullDiskAccessManager.shared.openFullDiskAccessSettings() },
        diskProvider: @escaping () -> DiskSpace = {
            let info = ScanEngine.readDiskInfo()
            return DiskSpace(totalBytes: info.totalSpace, freeBytes: info.freeSpace)
        },
        runningIdentifiers: @escaping () -> Set<String> = { NewJunkScanner.runningAppIdentifiers() },
        isAppRunning: @escaping (String) -> Bool = { bundleID in
            RunningAppGuard.systemIsRunning(bundleIdentifier: bundleID, appURL: nil)
        },
        trashOperation: @escaping (URL) throws -> String? = systemTrashItem,
        beforeGroup: (@Sendable (JunkKind) async -> Void)? = nil,
        schedulePollInterval: Duration = .seconds(30)
    ) {
        let canonicalHome = XcodeBuildMCPDerivedDataSupport.canonicalHomeDirectory(homeDirectory)
        let roots = varFolderRoots ?? VarFolderPolicy.defaultRoots
        let cleanupLog = CleanupLog(
            fileURL: canonicalHome.appendingPathComponent("Library/Logs/Awet/cleanup.log"),
            clock: now
        )
        let scanEngine = ScanEngine(
            homeDirectory: canonicalHome,
            tmpRoots: tmpRoots ?? TmpJunkPolicy.roots,
            systemRoots: systemScanPaths,
            now: now,
            isAppRunning: isAppRunning
        )
        let cleaningEngine = CleaningEngine(
            homeDirectory: canonicalHome,
            isAppRunning: isAppRunning,
            trashOperation: trashOperation,
            cleanupLog: cleanupLog,
            varFolderRoots: roots
        )
        self.home = canonicalHome
        self.fileManager = fileManager
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        self.hasDiskAccessProvider = hasDiskAccess
        self.openSettings = openDiskAccessSettings
        self.diskProvider = diskProvider
        self.scanEngine = scanEngine
        self.cleaningEngine = cleaningEngine
        self.varFolderRoots = roots
        self.legacyCategories = legacyCategories ?? Self.defaultLegacyCategories
        self.runningIdentifiersProvider = runningIdentifiers
        self.beforeGroup = beforeGroup
        self.trashOperation = trashOperation
        self.schedulePollInterval = schedulePollInterval
        if let projectFolders {
            let normalized = ProjectFolders.normalized(projectFolders)
            self.projectFoldersProvider = { normalized }
        } else {
            self.projectFoldersProvider = {
                ProjectFolders.load(defaults: defaults, home: canonicalHome, fileManager: fileManager)
            }
        }
        let historyURL = historyFileURL ?? canonicalHome
            .appendingPathComponent("Library/Application Support/Awet", isDirectory: true)
            .appendingPathComponent("history.json")
        let store = CleanRecordStore(fileURL: historyURL)
        self.historyStore = store
        self.history = store.load()
        self.excludedPaths = CleanupExclusions.paths(in: defaults)
        self.schedule = Self.loadSchedule(from: defaults)
        self.scheduleAnchor = now()
        self.hasDiskAccess = hasDiskAccess()
        self.disk = diskProvider()
        self.groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        restartScheduleLoop()
    }

    // MARK: - Scan

    public func scan() async {
        scanTask?.cancel()
        let generation = UUID()
        scanGeneration = generation
        isScanning = true
        groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        scannedCleanables = [:]
        scannedProjectArtifacts = [:]
        scannedBackups = [:]
        refreshDiskAccess()
        refreshLists()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performScan(generation: generation)
        }
        scanTask = task
        await task.value
        if scanGeneration == generation { scanTask = nil }
    }

    public func cancelScan() {
        scanTask?.cancel()
        scanGeneration = UUID()
        isScanning = false
        for index in groups.indices {
            if groups[index].state == .scanning || groups[index].state == .waiting {
                groups[index].state = .waiting
            }
        }
    }

    private func performScan(generation: UUID) async {
        refreshDiskAccess()
        refreshLists()
        if !hasDiskAccess {
            for index in groups.indices {
                groups[index].state = .needsDiskAccess
            }
            isScanning = false
            return
        }

        var cleanables: [String: CleanableItem] = [:]
        var projects: [String: ProjectArtifact] = [:]
        var backups: [String: DeviceBackup] = [:]

        for kind in JunkKind.allCases {
            if Task.isCancelled || scanGeneration != generation { return }
            guard let index = groups.firstIndex(where: { $0.kind == kind }) else { continue }
            groups[index].state = .scanning
            if let beforeGroup { await beforeGroup(kind) }
            if Task.isCancelled || scanGeneration != generation { return }

            let output = await scanKind(kind)
            if Task.isCancelled || scanGeneration != generation { return }
            cleanables.merge(output.cleanables) { _, new in new }
            projects.merge(output.projects) { _, new in new }
            backups.merge(output.backups) { _, new in new }
            let items = output.items
                .filter { !isExcluded($0) }
                .sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
            groups[index] = JunkGroup(kind: kind, state: .ready, items: items)
        }

        if Task.isCancelled || scanGeneration != generation { return }
        scannedCleanables = cleanables
        scannedProjectArtifacts = projects
        scannedBackups = backups
        lastScan = now()
        isScanning = false
        refreshDisk()
    }

    private struct KindOutput {
        var items: [JunkItem] = []
        var cleanables: [String: CleanableItem] = [:]
        var projects: [String: ProjectArtifact] = [:]
        var backups: [String: DeviceBackup] = [:]
    }

    private func scanKind(_ kind: JunkKind) async -> KindOutput {
        switch kind {
        case .cache:
            return await scanCache()
        case .project:
            return await scanProject()
        case .developer:
            return await scanDeveloper()
        case .installer:
            return await scanLegacy([.installers], kind: .installer)
        case .aiTools:
            return await scanLegacy([.aiApps], kind: .aiTools)
        case .largeFiles:
            return await scanLarge()
        case .phoneBackup:
            return await scanPhoneBackup()
        case .mail:
            return await scanLegacy([.mailAttachments], kind: .mail)
        }
    }

    private func scanCache() async -> KindOutput {
        var output = KindOutput()
        let legacy = legacyCategories.intersection(Set([CleaningCategory.systemJunk, .userCache]))
        for category in [CleaningCategory.systemJunk, .userCache] where legacy.contains(category) {
            let result = await scanEngine.scanCategory(category)
            if Task.isCancelled { return output }
            for item in result.items {
                mapLegacy(item, kind: .cache, into: &output)
            }
        }
        let scanner = NewJunkScanner(
            home: home,
            now: now(),
            runningIdentifiers: runningIdentifiersProvider(),
            varFolderRoots: varFolderRoots
        )
        let newItems = await Task.detached(priority: .userInitiated) {
            scanner.scanApplicationSupportCaches() + scanner.scanPerUserVarFolders()
        }.value
        if Task.isCancelled { return output }
        output.items.append(contentsOf: newItems.map { enforceRules($0) })
        return output
    }

    private func scanLegacy(_ categories: [CleaningCategory], kind: JunkKind) async -> KindOutput {
        var output = KindOutput()
        for category in categories where legacyCategories.contains(category) {
            let result = await scanEngine.scanCategory(category)
            if Task.isCancelled { return output }
            for item in result.items {
                mapLegacy(item, kind: kind, into: &output)
            }
        }
        return output
    }

    private func scanProject() async -> KindOutput {
        var output = KindOutput()
        let roots = projectFoldersProvider()
        guard !roots.isEmpty else { return output }
        let finder = ProjectJunkFinder(
            git: GitCommandLine(homeDirectory: home),
            excludedPaths: excludedPaths
        )
        let result: ProjectJunkScanResult? = await Task.detached(priority: .userInitiated) {
            try? await finder.scan(roots: roots) { _ in }
        }.value
        guard let result, !Task.isCancelled else { return output }
        for artifact in result.artifacts {
            let id = "project|\(artifact.url.path)"
            let size = FileSizeCalculator.privateSize(of: artifact.url) ?? artifact.size
            output.projects[id] = artifact
            output.items.append(enforceRules(JunkItem(
                id: id,
                name: artifact.url.lastPathComponent,
                paths: [artifact.url],
                bytes: size,
                method: .trash,
                suggested: true,
                note: "Folder ini dibuat ulang sama tool-nya."
            )))
        }
        return output
    }

    private func scanDeveloper() async -> KindOutput {
        var output = KindOutput()
        let legacy = legacyCategories.intersection(Set([CleaningCategory.xcodeJunk, .brewCache, .nodeCache, .dockerCache]))
        for category in [CleaningCategory.xcodeJunk, .brewCache, .nodeCache, .dockerCache]
        where legacy.contains(category) {
            let result = await scanEngine.scanCategory(category)
            if Task.isCancelled { return output }
            for item in result.items {
                mapLegacy(item, kind: .developer, into: &output)
            }
        }
        let scanner = NewJunkScanner(
            home: home,
            now: now(),
            runningIdentifiers: [],
            varFolderRoots: varFolderRoots
        )
        let newItems = await Task.detached(priority: .userInitiated) {
            scanner.scanDeveloperCaches()
        }.value
        if Task.isCancelled { return output }
        output.items.append(contentsOf: newItems.map { enforceRules($0) })
        return output
    }

    private func scanLarge() async -> KindOutput {
        var output = KindOutput()
        if legacyCategories.contains(.largeFiles) {
            let result = await scanEngine.scanCategory(.largeFiles)
            if Task.isCancelled { return output }
            for item in result.items {
                mapLegacy(item, kind: .largeFiles, into: &output)
            }
        }
        let scanner = NewJunkScanner(
            home: home,
            now: now(),
            runningIdentifiers: [],
            varFolderRoots: varFolderRoots
        )
        let avdItems = await Task.detached(priority: .userInitiated) {
            scanner.scanAndroidAVD()
        }.value
        if Task.isCancelled { return output }
        output.items.append(contentsOf: avdItems.map { enforceRules($0) })
        return output
    }

    private func scanPhoneBackup() async -> KindOutput {
        var output = KindOutput()
        let currentExclusions = excludedPaths
        let log = CleanupLog(
            fileURL: home.appendingPathComponent("Library/Logs/Awet/cleanup.log"),
            clock: now
        )
        let service = DeviceBackupService(
            homeDirectory: home,
            exclusions: { currentExclusions },
            cleanupLog: log
        )
        guard let scan = try? await service.scan(), !Task.isCancelled else { return output }
        for backup in scan.backups {
            let id = "phoneBackup|\(backup.url.path)"
            let size = FileSizeCalculator.privateSize(of: backup.url) ?? backup.allocatedSize
            output.backups[id] = backup
            output.items.append(enforceRules(JunkItem(
                id: id,
                name: backup.name,
                paths: [backup.url],
                bytes: size,
                method: .trash,
                suggested: false,
                note: "Salinan perangkat. Awet nggak nyentangnya otomatis."
            )))
        }
        return output
    }

    private func mapLegacy(_ cleanable: CleanableItem, kind: JunkKind, into output: inout KindOutput) {
        guard !cleanable.isActionItem, !cleanable.path.isEmpty else { return }
        let id = "\(kind.rawValue)|\(cleanable.path)"
        let paths = [URL(fileURLWithPath: cleanable.path)]
            + cleanable.companionPaths.map { URL(fileURLWithPath: $0) }
        let method: RemovalMethod = kind.isPersonal || cleanable.movesToTrash ? .trash : .permanent
        let item = enforceRules(JunkItem(
            id: id,
            name: cleanable.name,
            paths: paths,
            bytes: cleanable.size,
            method: method,
            suggested: cleanable.isSelected,
            note: cleanable.note
        ))
        output.cleanables[id] = cleanable
        output.items.append(item)
    }

    private func enforceRules(_ item: JunkItem) -> JunkItem {
        var copy = item
        if let kind = Self.kindFromID(item.id), kind.isPersonal {
            copy.suggested = false
            copy.method = .trash
        }
        return copy
    }

    private static func kindFromID(_ id: String) -> JunkKind? {
        guard let prefix = id.split(separator: "|").first else { return nil }
        switch prefix {
        case "avd": return .largeFiles
        case "appsupport-cache", "varfolder": return .cache
        default: return JunkKind(rawValue: String(prefix))
        }
    }

    private func kind(of item: JunkItem) -> JunkKind? {
        if let kind = Self.kindFromID(item.id) { return kind }
        return groups.first(where: { group in group.items.contains(where: { $0.id == item.id }) })?.kind
    }

    private func isExcluded(_ item: JunkItem) -> Bool {
        item.paths.contains { CleanupExclusions.excludes($0.path, paths: excludedPaths) }
    }

    // MARK: - Clean

    public func clean(_ items: [JunkItem]) async -> CleanResult {
        isCleaning = true
        defer { isCleaning = false }
        guard !items.isEmpty else { return CleanResult() }

        var result = CleanResult()
        var cleanedIDs: Set<String> = []
        let projectItems = items.filter { kind(of: $0) == .project }
        let backupItems = items.filter { kind(of: $0) == .phoneBackup }
        let engineItems = items.filter {
            let itemKind = kind(of: $0)
            return itemKind != .project && itemKind != .phoneBackup
        }

        if !projectItems.isEmpty {
            let roots = projectFoldersProvider()
            let log = CleanupLog(
                fileURL: home.appendingPathComponent("Library/Logs/Awet/cleanup.log"),
                clock: now
            )
            let finder = ProjectJunkFinder(
                git: GitCommandLine(homeDirectory: home),
                excludedPaths: excludedPaths,
                cleanupLog: log
            )
            var artifacts: [ProjectArtifact] = []
            var itemsByPath: [String: JunkItem] = [:]
            for item in projectItems {
                let path = item.paths.first?.path ?? item.id
                guard let artifact = scannedProjectArtifacts[item.id]
                    ?? scannedProjectArtifacts.values.first(where: { $0.url.path == path }) else {
                    result.failures.append(.init(path: path, reason: "Scan ulang dulu sebelum hapus folder proyek ini."))
                    continue
                }
                artifacts.append(artifact)
                itemsByPath[artifact.url.path] = item
            }
            let destinations = LockedBox<[String: String]>([:])
            let trash = trashOperation
            let report = finder.moveToTrash(artifacts, roots: roots) { url in
                let destination = try trash(url)
                if let destination {
                    destinations.withLock { $0[url.path] = destination }
                }
            }
            for artifact in report.moved {
                cleanedIDs.insert("project|\(artifact.url.path)")
                if let item = itemsByPath[artifact.url.path] {
                    result.trashedBytes = result.trashedBytes.saturatedSum(item.bytes)
                    result.bytesByKind[.project] = (result.bytesByKind[.project] ?? 0).saturatedSum(item.bytes)
                }
                if let destination = destinations.withLock({ $0[artifact.url.path] }) {
                    result.trashed[artifact.url] = URL(fileURLWithPath: destination)
                }
            }
            for failure in report.failures {
                result.failures.append(.init(
                    path: failure.url.path,
                    reason: Self.projectFailureText(failure.reason)
                ))
            }
        }

        if !backupItems.isEmpty {
            var backups: [(item: JunkItem, backup: DeviceBackup)] = []
            for item in backupItems {
                let path = item.paths.first?.path ?? item.id
                guard let backup = scannedBackups[item.id]
                    ?? scannedBackups.values.first(where: { $0.url.path == path }) else {
                    result.failures.append(.init(path: path, reason: "Scan ulang dulu sebelum hapus backup ini."))
                    continue
                }
                backups.append((item, backup))
            }
            let destinations = LockedBox<[String: String]>([:])
            let exclusions = excludedPaths
            let log = CleanupLog(
                fileURL: home.appendingPathComponent("Library/Logs/Awet/cleanup.log"),
                clock: now
            )
            let trash = trashOperation
            let service = DeviceBackupService(
                homeDirectory: home,
                trashHandler: { url in
                    let destination = try trash(url)
                    if let destination {
                        destinations.withLock { $0[url.path] = destination }
                    }
                },
                exclusions: { exclusions },
                cleanupLog: log
            )
            for (item, backup) in backups {
                do {
                    let removal = try await service.trash([backup])
                    if removal.removedPaths.contains(backup.url.path) {
                        cleanedIDs.insert(item.id)
                        result.trashedBytes = result.trashedBytes.saturatedSum(item.bytes)
                        result.bytesByKind[.phoneBackup] = (result.bytesByKind[.phoneBackup] ?? 0).saturatedSum(item.bytes)
                        if let destination = destinations.withLock({ $0[backup.url.path] }) {
                            result.trashed[backup.url] = URL(fileURLWithPath: destination)
                        }
                    } else {
                        let detail = removal.errors.first ?? "Backup gagal dipindahkan ke Tempat Sampah."
                        result.failures.append(.init(path: backup.url.path, reason: "Gagal memindahkan backup: \(detail)"))
                    }
                } catch {
                    result.failures.append(.init(
                        path: backup.url.path,
                        reason: "Gagal memindahkan backup: \(error.localizedDescription)"
                    ))
                }
            }
        }

        if !engineItems.isEmpty {
            var pairs: [(item: JunkItem, cleanable: CleanableItem)] = []
            for item in engineItems {
                guard let path = item.paths.first?.path, !path.isEmpty else {
                    result.failures.append(.init(path: item.id, reason: "Item ini nggak punya lokasi file."))
                    continue
                }
                let cached = scannedCleanables[item.id]
                let itemKind = kind(of: item) ?? .cache
                let category = cached?.category ?? fallbackCategory(for: itemKind, path: path)
                let companions = item.paths.dropFirst().map(\.path)
                let cleanable = CleanableItem(
                    name: item.name,
                    path: path,
                    size: item.bytes,
                    category: category,
                    isSelected: true,
                    lastModified: cached?.lastModified,
                    companionPaths: companions,
                    note: item.note,
                    movesToTrash: item.method == .trash
                )
                pairs.append((item, cleanable))
            }
            let requestedPaths = Set(engineItems.flatMap { $0.paths.map(\.path) })
            let engineResult = await cleaningEngine.cleanItems(
                pairs.map(\.cleanable),
                unattended: false,
                logSource: "manual"
            ) { _ in }
            result.freedBytes = result.freedBytes.saturatedSum(engineResult.freedSpace)
            result.trashedBytes = result.trashedBytes.saturatedSum(engineResult.trashedSpace)
            for (item, cleanable) in pairs {
                if engineResult.cleanedPaths.contains(cleanable.path) {
                    cleanedIDs.insert(item.id)
                    let itemKind = kind(of: item) ?? .cache
                    result.bytesByKind[itemKind] = (result.bytesByKind[itemKind] ?? 0).saturatedSum(item.bytes)
                } else {
                    result.failures.append(.init(
                        path: item.paths.first?.path ?? cleanable.path,
                        reason: failureText(item: item, cleanable: cleanable, result: engineResult)
                    ))
                }
            }
            for (source, destination) in engineResult.trashedDestinations
            where requestedPaths.contains(source) {
                let original = URL(fileURLWithPath: source)
                if result.trashed[original] == nil {
                    result.trashed[original] = URL(fileURLWithPath: destination)
                }
            }
        }

        if !cleanedIDs.isEmpty {
            groups = groups.map { group in
                var updated = group
                updated.items.removeAll { cleanedIDs.contains($0.id) }
                return updated
            }
            scannedCleanables = scannedCleanables.filter { !cleanedIDs.contains($0.key) }
            scannedProjectArtifacts = scannedProjectArtifacts.filter { !cleanedIDs.contains($0.key) }
            scannedBackups = scannedBackups.filter { !cleanedIDs.contains($0.key) }
        }
        if result.freedBytes > 0 || result.trashedBytes > 0 {
            let record = CleanRecord(
                date: now(),
                title: "Bersihkan",
                freedBytes: result.freedBytes,
                trashedBytes: result.trashedBytes
            )
            history = historyStore.append(record)
            disk.freeBytes = disk.totalBytes > 0
                ? min(disk.totalBytes, disk.freeBytes.saturatedSum(result.freedBytes))
                : disk.freeBytes.saturatedSum(result.freedBytes)
        }
        return result
    }

    private func fallbackCategory(for kind: JunkKind, path: String) -> CleaningCategory {
        switch kind {
        case .project: return .userCache
        case .installer: return .installers
        case .aiTools: return .aiApps
        case .mail: return .mailAttachments
        case .largeFiles:
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return .userCache
            }
            if path.contains("/.android/avd/") { return .userCache }
            return .largeFiles
        case .cache:
            if TmpJunkPolicy.contains(path) || VarFolderPolicy.isEntry(path, roots: varFolderRoots) {
                return .systemJunk
            }
            return .userCache
        case .developer: return .xcodeJunk
        case .phoneBackup: return .userCache
        }
    }

    private func failureText(
        item: JunkItem,
        cleanable: CleanableItem,
        result: CleaningEngine.CleaningResult
    ) -> String {
        if result.protectedPaths.contains(cleanable.path)
            || FileProtection.isProtectedFromDeletion(path: cleanable.path) {
            return "Dilindungi sistem macOS, jadi nggak bisa dihapus."
        }
        if let skipped = result.skippedPaths[cleanable.path] {
            return Self.reasonText(skipped, name: item.name)
        }
        if result.requiresAdmin.contains(where: { $0.path == cleanable.path }) {
            return "Butuh izin admin buat hapus \(item.name)."
        }
        if let error = result.errors.first(where: { $0.contains(cleanable.path) || $0.contains(item.name) }) {
            return "Gagal menghapus \(item.name): \(Self.reasonText(error, name: item.name))"
        }
        return "Nggak bisa menghapus \(item.name)."
    }

    private static func reasonText(_ reason: String, name: String) -> String {
        let lower = reason.lowercased()
        if lower.contains("outside the folders") || lower.contains("unsafe path") || lower.contains("symlink") {
            return "Di luar folder yang boleh dibersihkan Awet."
        }
        if lower.contains("excluded") {
            return "Folder ini ada di daftar kecualian."
        }
        if lower.contains("protected") || lower.contains("sip") {
            return "Dilindungi sistem macOS, jadi nggak bisa dihapus."
        }
        if lower.contains("trash") {
            return "Tempat Sampah dikosongin lewat Finder."
        }
        if lower.contains("claude") && lower.contains("running") {
            return "Tutup Claude dulu sebelum menghapus ini."
        }
        if lower.contains("session is open") {
            return "Sesi ini masih terbuka. Tutup dulu, lalu scan ulang."
        }
        if lower.contains("temporary entry") {
            return "Item sementara masih dipakai atau belum berumur 3 hari."
        }
        if lower.contains("permission") || lower.contains("administrator") || lower.contains("admin") {
            return "Butuh izin admin buat hapus \(name)."
        }
        if lower.contains("no longer") || lower.contains("not exist") {
            return "File sudah nggak ada."
        }
        return "Nggak bisa menghapus \(name)."
    }

    private static func projectFailureText(_ rejection: ProjectArtifactRejection?) -> String {
        guard let rejection else { return "Folder proyek ini gagal diperiksa ulang." }
        switch rejection {
        case .notAnArtifact: return "Bukan folder build atau dependensi yang dikenal."
        case .outsideProjectFolders: return "Di luar folder proyek."
        case .scanRoot: return "Ini folder proyeknya sendiri."
        case .excludedByUser: return "Folder ini ada di daftar kecualian."
        case .symlink: return "Lewat symlink, jadi Awet nggak hapus."
        case .notADirectory: return "Bukan folder."
        case .insideAnotherArtifact: return "Ada di dalam folder dependensi lain."
        case .insideHiddenFolder: return "Ada di dalam folder tersembunyi yang dikelola tool."
        case .cloudPlaceholder: return "Masih di iCloud, belum ada di Mac ini."
        case .containsRepository: return "Isinya repository git."
        case .missingProjectMarker: return "Nggak ada file proyek yang cocok di sebelahnya."
        case .missingContentSignature: return "Isinya nggak kelihatan hasil generate."
        case .trackedByGit: return "Git masih track file di dalamnya."
        case .notIgnoredByGit: return "Git nggak mengabaikan folder ini."
        case .gitUnavailable: return "Git nggak bisa konfirmasi folder ini diabaikan."
        }
    }

    // MARK: - Put back

    public func putBack(_ result: CleanResult) async -> CleanResult {
        var failures: [CleanResult.Failure] = []
        var remaining: [URL: URL] = [:]
        let pairs = result.trashed.sorted { $0.key.path < $1.key.path }
        for (original, trashed) in pairs {
            let originalPath = original.path
            if Self.entryExists(atPath: originalPath) {
                failures.append(.init(path: originalPath, reason: "File di lokasi aslinya sudah ada, jadi nggak ditimpa."))
                remaining[original] = trashed
                continue
            }
            guard fileManager.fileExists(atPath: trashed.path) else {
                failures.append(.init(path: originalPath, reason: "Salinan di Tempat Sampah sudah nggak ada."))
                remaining[original] = trashed
                continue
            }
            do {
                try fileManager.createDirectory(
                    at: original.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if Self.entryExists(atPath: originalPath) {
                    failures.append(.init(path: originalPath, reason: "File di lokasi aslinya sudah ada, jadi nggak ditimpa."))
                    remaining[original] = trashed
                    continue
                }
                try fileManager.moveItem(at: trashed, to: original)
            } catch {
                failures.append(.init(
                    path: originalPath,
                    reason: "Gagal mengembalikan file: \(error.localizedDescription)"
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
    }

    public func include(_ path: String) {
        CleanupExclusions.remove(path, in: defaults)
        excludedPaths = CleanupExclusions.paths(in: defaults)
    }

    public func openDiskAccessSettings() {
        openSettings()
    }

    public func refreshDiskAccess() {
        hasDiskAccess = hasDiskAccessProvider()
    }

    private func refreshLists() {
        excludedPaths = CleanupExclusions.paths(in: defaults)
        history = historyStore.load()
    }

    private func refreshDisk() {
        disk = diskProvider()
    }

    // MARK: - Weekly schedule

    public func setSchedule(_ schedule: CleanSchedule) {
        self.schedule = Self.normalized(schedule)
        saveSchedule()
        scheduleAnchor = now()
        scheduleLastRun = nil
        restartScheduleLoop()
    }

    /// Runs the scheduled clean when the next weekly slot has passed. Returns
    /// true when a run happened. Also called by the background loop, which
    /// needs no window or run loop on the main thread.
    @discardableResult
    func runScheduledCleanIfDue() async -> Bool {
        guard schedule.enabled else { return false }
        let current = now()
        let reference = scheduleLastRun ?? scheduleAnchor
        guard let next = nextRunDate(after: reference), current >= next else { return false }
        scheduleLastRun = current
        await performScheduledClean()
        return true
    }

    private func performScheduledClean() async {
        guard !isScanning, !isCleaning else { return }
        await scan()
        let selected = groups
            .filter { !$0.kind.isPersonal }
            .flatMap { $0.items.filter { $0.suggested } }
        guard !selected.isEmpty else { return }
        _ = await clean(selected)
    }

    private func restartScheduleLoop() {
        scheduleTask?.cancel()
        scheduleTask = nil
        guard schedule.enabled else { return }
        let interval = schedulePollInterval
        scheduleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return }
                guard let self, self.schedule.enabled else { return }
                _ = await self.runScheduledCleanIfDue()
            }
        }
    }

    private func nextRunDate(after reference: Date) -> Date? {
        let hour = schedule.minute / 60
        let minute = schedule.minute % 60
        let calendarWeekday = schedule.weekday % 7 + 1
        let components = DateComponents(hour: hour, minute: minute, second: 0, weekday: calendarWeekday)
        return calendar.nextDate(after: reference, matching: components, matchingPolicy: .nextTime)
    }

    private func saveSchedule() {
        if let data = try? JSONEncoder().encode(schedule) {
            defaults.set(data, forKey: Self.scheduleDefaultsKey)
        }
    }

    private static func loadSchedule(from defaults: UserDefaults) -> CleanSchedule {
        guard let data = defaults.data(forKey: scheduleDefaultsKey),
              let decoded = try? JSONDecoder().decode(CleanSchedule.self, from: data) else {
            return CleanSchedule()
        }
        return normalized(decoded)
    }

    private static func normalized(_ schedule: CleanSchedule) -> CleanSchedule {
        var copy = schedule
        copy.weekday = min(max(schedule.weekday, 1), 7)
        copy.minute = min(max(schedule.minute, 0), 23 * 60 + 59)
        return copy
    }
}
