import AwetCore
import Foundation

/// Removes found items one by one and counts only what really left.
struct JunkCleaner {
    struct Outcome {
        var result = CleanResult()
        /// Items that are gone completely.
        var gone: Set<String> = []
        /// Items that lost some of their files, with what is left.
        var shrunk: [FoundItem] = []
        /// How much each path in `result.trashed` weighs.
        var trashedSizes: [URL: Int64] = [:]
    }

    let home: URL
    let engine: CleaningEngine
    let projectRoots: [URL]
    let excludedPaths: [String]
    let cleanupLog: CleanupLog
    let trash: (URL) throws -> String?
    /// Nobody is watching: everything has to stay recoverable.
    let isUnattended: Bool
    /// Asked right before each item, because an app can open at any moment.
    let runningApps: @MainActor () async -> RunningApps
    /// Read once, right before the first item goes.
    let openFiles: @Sendable () -> OpenFiles
    let quietTime: TimeInterval

    func clean(_ found: [FoundItem]) async -> Outcome {
        var outcome = Outcome()
        let openFiles = openFiles, quietTime = quietTime
        let use = await runDetached { UseCheck(files: openFiles(), now: Date(), quietFor: quietTime) }
        for entry in found {
            if let reason = await runningApps().reasonToWait(for: entry, home: home) {
                fail(entry.item.paths.first?.path ?? entry.item.id, reason, &outcome)
                continue
            }
            switch entry.source {
            case .files(let files): await remove(files, of: entry, use, &outcome)
            case .project(let artifacts): await remove(artifacts, of: entry, use, &outcome)
            case .backup(let backup): await remove(backup, of: entry, use, &outcome)
            case .homebrew(let versions): await remove(versions, of: entry, use, &outcome)
            }
        }
        return outcome
    }

    /// Why each of these paths has to stay for now.
    private func reasonsToWait(_ paths: [String], _ use: UseCheck, checksWrites: Bool) async -> [String: CleanRefusal] {
        let home = home
        return await runDetached {
            paths.reduce(into: [:]) { $0[$1] = use.reasonToWait(for: $1, home: home, checksWrites: checksWrites) }
        }
    }

    private func fail(_ path: String, _ reason: String, _ outcome: inout Outcome) {
        outcome.result.failures.append(.init(path: path, reason: reason))
    }

    private func count(_ bytes: Int64, _ kind: JunkKind, _ outcome: inout Outcome) {
        outcome.result.bytesByKind[kind] = (outcome.result.bytesByKind[kind] ?? 0).saturatedSum(bytes)
    }

    // MARK: - Files and folders

    private func remove(_ files: [CleanableItem], of entry: FoundItem, _ use: UseCheck, _ outcome: inout Outcome) async {
        let files = files.map { file in
            var file = file
            file.movesToTrash = entry.item.method == .trash
            return file
        }
        // The user's mail attachments are copies; every other kind waits for whoever has it open.
        let waiting = entry.kind == .mail ? [:] : await reasonsToWait(
            files.flatMap { [$0.path] + $0.companionPaths }, use, checksWrites: entry.item.method == .permanent)
        func reason(_ file: CleanableItem) -> CleanRefusal? { ([file.path] + file.companionPaths).lazy.compactMap { waiting[$0] }.first }
        let result = await engine.cleanItems(
            files.filter { reason($0) == nil }, unattended: isUnattended, logSource: isUnattended ? "scheduled" : "manual"
        )
        outcome.result.freedBytes = outcome.result.freedBytes.saturatedSum(result.freedSpace)
        outcome.result.trashedBytes = outcome.result.trashedBytes.saturatedSum(result.trashedSpace)
        let bytes = result.freedSpace.saturatedSum(result.trashedSpace)
        if bytes > 0 { count(bytes, entry.kind, &outcome) }
        for (source, destination) in result.trashedDestinations {
            let url = URL(fileURLWithPath: source)
            outcome.result.trashed[url] = URL(fileURLWithPath: destination)
            outcome.trashedSizes[url] = files.first { $0.path == source }?.size ?? 0
        }
        let left = files.filter { !result.cleanedPaths.contains($0.path) }.map { file in
            guard let size = result.remainingSizes[file.path] else { return file }
            var file = file
            file.size = size
            file.companionPaths.removeAll { !FileManager.default.fileExists(atPath: $0) }
            return file
        }
        for file in left {
            fail(file.path, (reason(file) ?? result.refusals[file.path] ?? .notCleanable).text, &outcome)
        }
        if left.isEmpty {
            outcome.gone.insert(entry.item.id)
        } else if left.count < files.count || !result.remainingSizes.isEmpty {
            outcome.shrunk.append(entry.keeping(left))
        }
    }

    // MARK: - Project folders

    private func remove(_ artifacts: [ProjectArtifact], of entry: FoundItem, _ use: UseCheck, _ outcome: inout Outcome) async {
        let finder = ProjectJunkFinder(
            cleanupLog: cleanupLog, git: GitCommandLine(homeDirectory: home), excludedPaths: excludedPaths
        )
        let waiting = await reasonsToWait(artifacts.map(\.url.path), use, checksWrites: true)
        for (path, reason) in waiting.sorted(by: { $0.key < $1.key }) { fail(path, reason.text, &outcome) }
        let free = artifacts.filter { waiting[$0.url.path] == nil }
        let roots = projectRoots
        let destinations = LockedBox<[URL: String]>([:])
        let trash = trash
        let report = await runDetached {
            finder.moveToTrash(free, roots: roots) { url in
                let path = try trash(url)
                destinations.withLock { $0[url] = path }
            }
        }
        for failure in report.failures {
            fail(failure.url.path, failure.reason?.text ?? t("Folder proyek ini gagal dipindah ke Tong Sampah."), &outcome)
        }
        for artifact in report.moved {
            trashed(artifact.size, entry.kind, at: artifact.url, to: destinations.withLock { $0[artifact.url] }, &outcome)
        }
        let left = artifacts.filter { artifact in
            waiting[artifact.url.path] != nil || report.failures.contains { $0.url == artifact.url }
        }
        if left.isEmpty {
            outcome.gone.insert(entry.item.id)
        } else if left.count < artifacts.count {
            outcome.shrunk.append(entry.keeping(left))
        }
    }

    // MARK: - Phone backups

    private func remove(_ backup: DeviceBackup, of entry: FoundItem, _ use: UseCheck, _ outcome: inout Outcome) async {
        if let holder = await runDetached({ use.files.holder(of: backup.url.path) }) {
            return fail(backup.url.path, CleanRefusal.inUse(holder).text, &outcome)
        }
        let destination = LockedBox<String?>(nil)
        let trash = trash
        let excluded = excludedPaths
        let service = DeviceBackupService(
            cleanupLog: cleanupLog,
            homeDirectory: home,
            trashHandler: { url in
                let path = try trash(url)
                destination.withLock { $0 = path }
            },
            exclusions: { excluded }
        )
        let removal = try? await service.trash([backup])
        if removal?.removedPaths.contains(backup.url.path) == true {
            outcome.gone.insert(entry.item.id)
            trashed(entry.item.bytes, entry.kind, at: backup.url, to: destination.withLock { $0 }, &outcome)
        } else {
            fail(backup.url.path, t("Cadangan ini berubah atau nggak bisa dipindah. Scan ulang dulu."), &outcome)
        }
    }

    // MARK: - Homebrew

    private func remove(_ versions: HomebrewVersions, of entry: FoundItem, _ use: UseCheck, _ outcome: inout Outcome) async {
        let kegs = entry.item.paths
        // Homebrew has no Trash, so it is never asked while nobody watches.
        var refusal: CleanRefusal? = isUnattended ? .notCleanable : nil
        if kegs.contains(where: { CleanupExclusions.excludes($0.path, paths: excludedPaths) }) { refusal = .excluded }
        if refusal == nil { refusal = await reasonsToWait(kegs.map(\.path), use, checksWrites: false).values.first }
        if let refusal { return fail(kegs.first?.path ?? entry.item.id, refusal.text, &outcome) }
        let sizes = await runDetached { kegs.map { FileSizeCalculator.measure($0).bytes } }
        let left = Set(await versions.remove(kegs).map(\.path))
        for (keg, size) in zip(kegs, sizes) {
            guard !left.contains(keg.path) else {
                fail(keg.path, t("Homebrew nggak jadi buang yang ini. Scan ulang dulu."), &outcome)
                continue
            }
            outcome.result.freedBytes = outcome.result.freedBytes.saturatedSum(size)
            count(size, entry.kind, &outcome)
            cleanupLog.record(source: "manual", category: "Homebrew", action: .removed, path: keg.path, bytes: size)
        }
        if left.isEmpty {
            outcome.gone.insert(entry.item.id)
        } else if left.count < kegs.count {
            outcome.shrunk.append(entry.keeping(paths: kegs.filter { left.contains($0.path) }, bytes: zip(kegs, sizes).reduce(0) {
                left.contains($1.0.path) ? $0 + $1.1 : $0
            }))
        }
    }

    private func trashed(_ bytes: Int64, _ kind: JunkKind, at url: URL, to destination: String?, _ outcome: inout Outcome) {
        outcome.result.trashedBytes = outcome.result.trashedBytes.saturatedSum(bytes)
        count(bytes, kind, &outcome)
        guard let destination else { return }
        outcome.result.trashed[url] = URL(fileURLWithPath: destination)
        outcome.trashedSizes[url] = bytes
    }
}

private extension ProjectArtifactRejection {
    var text: String {
        switch self {
        case .notAnArtifact: return t("Bukan folder build atau dependensi yang dikenal.")
        case .outsideProjectFolders: return t("Di luar folder proyek.")
        case .scanRoot: return t("Ini folder proyeknya sendiri.")
        case .excludedByUser: return t("Folder ini ada di daftar kecualian.")
        case .symlink: return t("Ini cuma jalan pintas ke folder lain, jadi Awet nggak hapus.")
        case .notADirectory: return t("Bukan folder.")
        case .insideAnotherArtifact: return t("Ada di dalam folder dependensi lain.")
        case .insideHiddenFolder: return t("Ada di dalam folder tersembunyi yang dikelola tool.")
        case .cloudPlaceholder: return t("Masih di iCloud, belum ada di Mac ini.")
        case .containsRepository: return t("Ada repository git di dalamnya.")
        case .missingProjectMarker: return t("Nggak ada file proyek yang cocok di sebelahnya.")
        case .missingContentSignature: return t("Isinya nggak kelihatan hasil generate.")
        case .trackedByGit: return t("Git masih mencatat file di dalamnya.")
        case .notIgnoredByGit: return t("Git nggak mengabaikan folder ini.")
        case .gitUnavailable: return t("Git nggak bisa memastikan folder ini diabaikan.")
        }
    }
}
