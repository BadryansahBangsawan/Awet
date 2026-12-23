import AwetCore
import Foundation

/// Finds what fills each tile. Everything runs off the main actor, and a
/// cancelled scan stops its file walks too.
struct JunkScanner: Sendable {
    let home: URL
    let engine: ScanEngine
    let engineCategories: Set<CleaningCategory>
    let varFolderRoots: [URL]
    let tmpRoots: [String]
    let projectRoots: [URL]
    let excludedPaths: [String]
    let cleanupLog: CleanupLog
    let now: Date
    let homebrew: HomebrewVersions?
    let unavailableSimulators: @Sendable () -> String?
    private let finder: ProjectJunkFinder
    /// Two tiles need the project folders, which are read once.
    private let survey: Task<ProjectSurvey, Never>

    init(
        home: URL, engine: ScanEngine, engineCategories: Set<CleaningCategory>, varFolderRoots: [URL], tmpRoots: [String],
        projectRoots: [URL], excludedPaths: [String], cleanupLog: CleanupLog, now: Date,
        homebrew: HomebrewVersions?, unavailableSimulators: @escaping @Sendable () -> String?
    ) {
        self.home = home
        self.engine = engine
        self.engineCategories = engineCategories
        self.varFolderRoots = varFolderRoots
        self.tmpRoots = tmpRoots
        self.projectRoots = projectRoots
        self.excludedPaths = excludedPaths
        self.cleanupLog = cleanupLog
        self.now = now
        self.homebrew = homebrew
        self.unavailableSimulators = unavailableSimulators
        let finder = ProjectJunkFinder(cleanupLog: cleanupLog, git: GitCommandLine(homeDirectory: home), excludedPaths: excludedPaths)
        self.finder = finder
        survey = Task.detached(priority: .userInitiated) { finder.look(through: projectRoots) }
    }

    /// Stops with the tile that waits for it.
    private func surveyed() async -> ProjectSurvey {
        await withTaskCancellationHandler { await survey.value } onCancel: { survey.cancel() }
    }

    /// Nil without a complete picture of the projects.
    private func rustVersions() async -> Set<String>? {
        guard !projectRoots.isEmpty, projectRoots.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return OldToolVersions.rustVersions(askedIn: await surveyed().rustFiles)
    }

    func scan(_ kind: JunkKind) async -> [FoundItem] {
        let places = NewJunkScanner(home: home, now: now, varFolderRoots: varFolderRoots, unavailableSimulators: unavailableSimulators)
        switch kind {
        case .cache:
            return await engineItems([.systemJunk, .userCache], kind: kind)
                + detached { places.scanApplicationSupportCaches() + places.scanPerUserVarFolders() + places.scanOldTools(.cache, rustVersions: nil) }
        case .project:
            return await projects()
        case .developer:
            // Homebrew takes seconds to answer, so the rest does not wait for it.
            async let homebrew = homebrewVersions()
            let asked = await rustVersions()
            return await engineItems([.xcodeJunk, .brewCache, .nodeCache, .dockerCache], kind: kind)
                + detached {
                    places.scanPackageStores(kind) + places.scanOldTools(kind, rustVersions: asked) + places.scanUnavailableSimulators()
                } + homebrew
        case .installer:
            return await engineItems([.installers], kind: kind) + detached { places.scanDeviceUpdates() }
        case .aiTools:
            return await engineItems([.aiApps], kind: kind) + detached {
                places.scanAgentSessions(in: tmpRoots) + places.scanPackageStores(kind) + places.scanOldTools(kind, rustVersions: nil)
            }
        case .largeFiles:
            return await engineItems([.largeFiles], kind: kind) + detached { places.scanAndroidAVD() }
        case .phoneBackup:
            return await phoneBackups()
        case .mail:
            return await engineItems([.mailAttachments], kind: kind)
        }
    }

    private func engineItems(_ categories: [CleaningCategory], kind: JunkKind) async -> [FoundItem] {
        var found: [FoundItem] = []
        for category in categories where engineCategories.contains(category) && !Task.isCancelled {
            found += await engine.scanCategory(category).items
                .filter { !$0.isActionItem }
                .map { FoundItem(sayingTrash($0), kind: kind).named(after: home) }
        }
        return found
    }

    private func homebrewVersions() async -> [FoundItem] {
        guard let homebrew, case let kegs = await homebrew.old(), !kegs.isEmpty else { return [] }
        return await detached {
            let bytes = kegs.reduce(Int64(0)) { $0.saturatedSum(FileSizeCalculator.measure($1).bytes) }
            guard bytes > 0 else { return [] }
            let names = kegs.map { "\($0.deletingLastPathComponent().lastPathComponent) \($0.lastPathComponent)" }
            let item = JunkItem(
                id: "homebrew|\(homebrew.prefix.path)", name: t("Homebrew lama"), paths: kegs, bytes: bytes, method: .permanent,
                suggested: false, note: t("%@. Homebrew sendiri yang buang, dan bisa pasang lagi kalau perlu.", names.joined(separator: ", ")))
            return [FoundItem(item, kind: .developer, source: .homebrew(homebrew))]
        }
    }

    /// The engine always moves this build folder to the Trash; the item says so.
    private func sayingTrash(_ item: CleanableItem) -> CleanableItem {
        guard XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(item.path, homeDirectory: home) else { return item }
        var item = item
        item.movesToTrash = true
        return item
    }

    private func projects() async -> [FoundItem] {
        guard !projectRoots.isEmpty else { return [] }
        guard let result = try? await finder.scan(roots: projectRoots, survey: surveyed()) else { return [] }
        return result.projects.map { project in
            let isRecent = project.lastUsed.map { now.timeIntervalSince($0) < Self.projectIsQuietAfter } ?? true
            let kinds = Set(project.artifacts.map(\.kind)).sorted().joined(separator: ", ")
            return FoundItem(
                JunkItem(
                    id: "project|\(project.folder.path)", name: project.folder.lastPathComponent,
                    paths: project.artifacts.map(\.url), bytes: project.bytes, method: .trash, suggested: !isRecent,
                    note: isRecent
                        ? t("%@. Proyeknya baru dipakai, jadi nggak dicentang otomatis.", kinds)
                        : t("%@. Dibikin ulang pas proyeknya dibuka lagi.", kinds),
                    isOnOtherDisk: ProjectFolders.isOnOtherDisk(project.folder, home: home)
                ),
                kind: .project, source: .project(project.artifacts)
            )
        }
    }

    /// A project nobody touched this long can wait for its packages when it is opened again.
    private static let projectIsQuietAfter: TimeInterval = 14 * 24 * 60 * 60

    private func phoneBackups() async -> [FoundItem] {
        let excluded = excludedPaths
        let service = DeviceBackupService(cleanupLog: cleanupLog, homeDirectory: home, exclusions: { excluded })
        guard let scan = try? await service.scan() else { return [] }
        return await detached {
            scan.backups.map { backup in
                FoundItem(
                    JunkItem(
                        id: "phoneBackup|\(backup.url.path)", name: backup.name, paths: [backup.url],
                        bytes: FileSizeCalculator.privateSize(of: backup.url) ?? backup.allocatedSize,
                        method: .trash, suggested: false,
                        note: t("Cadangan perangkat kamu, jadi nggak dicentang otomatis.")
                    ),
                    kind: .phoneBackup, source: .backup(backup)
                )
            }
        }
    }

    private func detached(_ work: @escaping @Sendable () -> [FoundItem]) async -> [FoundItem] {
        await runDetached(work)
    }
}

/// Runs blocking work off the caller's actor. A plain detached task keeps
/// going when its caller is cancelled; this one stops with it.
func runDetached<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
    let task = Task.detached(priority: .userInitiated, operation: work)
    return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
}
