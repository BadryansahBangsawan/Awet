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
    let runningApps: @MainActor () -> RunningApps

    func clean(_ found: [FoundItem]) async -> Outcome {
        var outcome = Outcome()
        for entry in found {
            if let reason = await runningApps().reasonToWait(for: entry, home: home) {
                fail(entry.item.paths.first?.path ?? entry.item.id, reason, &outcome)
                continue
            }
            switch entry.source {
            case .files(let files): await remove(files, of: entry, &outcome)
            case .project(let artifacts): await remove(artifacts, of: entry, &outcome)
            case .backup(let backup): await remove(backup, of: entry, &outcome)
            }
        }
        return outcome
    }

    private func fail(_ path: String, _ reason: String, _ outcome: inout Outcome) {
        outcome.result.failures.append(.init(path: path, reason: reason))
    }

    private func count(_ bytes: Int64, _ kind: JunkKind, _ outcome: inout Outcome) {
        outcome.result.bytesByKind[kind] = (outcome.result.bytesByKind[kind] ?? 0).saturatedSum(bytes)
    }

    // MARK: - Files and folders

    private func remove(_ files: [CleanableItem], of entry: FoundItem, _ outcome: inout Outcome) async {
        let files = files.map { file in
            var file = file
            file.movesToTrash = entry.item.method == .trash
            return file
        }
        let result = await engine.cleanItems(
            files, unattended: isUnattended, logSource: isUnattended ? "scheduled" : "manual"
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
            fail(file.path, (result.refusals[file.path] ?? .notCleanable).text, &outcome)
        }
        if left.isEmpty {
            outcome.gone.insert(entry.item.id)
        } else if left.count < files.count || !result.remainingSizes.isEmpty {
            outcome.shrunk.append(entry.keeping(left))
        }
    }

    // MARK: - Project folders

    private func remove(_ artifacts: [ProjectArtifact], of entry: FoundItem, _ outcome: inout Outcome) async {
        let finder = ProjectJunkFinder(
            cleanupLog: cleanupLog, git: GitCommandLine(homeDirectory: home), excludedPaths: excludedPaths
        )
        let roots = projectRoots
        let destinations = LockedBox<[URL: String]>([:])
        let trash = trash
        let report = await runDetached {
            finder.moveToTrash(artifacts, roots: roots) { url in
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
        let left = artifacts.filter { artifact in report.failures.contains { $0.url == artifact.url } }
        if left.isEmpty {
            outcome.gone.insert(entry.item.id)
        } else if left.count < artifacts.count {
            outcome.shrunk.append(entry.keeping(left))
        }
    }

    // MARK: - Phone backups

    private func remove(_ backup: DeviceBackup, of entry: FoundItem, _ outcome: inout Outcome) async {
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
