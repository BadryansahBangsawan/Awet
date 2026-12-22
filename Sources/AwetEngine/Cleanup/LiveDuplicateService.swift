import Darwin
import Foundation
import Observation

/// Public duplicate service for identical files and similar photos. Converts
/// the engine's groups into `DuplicateSet` and refuses to trash the last copy
/// of a set, even when two trash calls race.
@MainActor
@Observable
public final class LiveDuplicateService: DuplicateService {
    public var files: Loadable<[DuplicateSet]> = .idle
    public var photos: Loadable<[DuplicateSet]> = .idle

    private let fileFolders: [URL]
    private let photoFolders: [URL]
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let trashOperation: (URL) throws -> String?
    private let photoFinder: SimilarPhotoFinder
    private let cleanupLog: CleanupLog
    private let gate = SerialGate()
    private var filesTask: Task<Void, Never>?
    private var photosTask: Task<Void, Never>?

    public convenience init() {
        self.init(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileFolders: [URL]? = nil,
        photoFolders: [URL]? = nil,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        trashOperation: @escaping (URL) throws -> String? = systemTrashItem
    ) {
        let home = XcodeBuildMCPDerivedDataSupport.canonicalHomeDirectory(homeDirectory)
        self.fileFolders = fileFolders ?? ["Downloads", "Documents", "Desktop"].map {
            home.appendingPathComponent($0, isDirectory: true)
        }
        self.photoFolders = photoFolders ?? [home.appendingPathComponent("Pictures", isDirectory: true)]
        self.defaults = defaults
        self.fileManager = fileManager
        self.trashOperation = trashOperation
        self.photoFinder = SimilarPhotoFinder(fileManager: fileManager)
        self.cleanupLog = CleanupLog(
            fileURL: home.appendingPathComponent("Library/Logs/Awet/cleanup.log")
        )
    }

    // MARK: - Scanning

    public func scanFiles() async {
        filesTask?.cancel()
        files = .loading(progress: nil)
        let task = Task { @MainActor [weak self] in
            await self?.performFileScan()
        }
        filesTask = task
        await task.value
        if !task.isCancelled { filesTask = nil }
    }

    public func scanPhotos() async {
        photosTask?.cancel()
        photos = .loading(progress: nil)
        let task = Task { @MainActor [weak self] in
            await self?.performPhotoScan()
        }
        photosTask = task
        await task.value
        if !task.isCancelled { photosTask = nil }
    }

    private func performFileScan() async {
        let folders = fileFolders.filter { isDirectory($0) }
        guard !folders.isEmpty else {
            files = .failed("Folder buat scan nggak ketemu.")
            return
        }
        let exclusionDefaults = self.defaults
        let finder = DuplicateFinder(
            fileManager: fileManager,
            cleanupLog: cleanupLog,
            exclusions: { CleanupExclusions.paths(in: exclusionDefaults) }
        )
        var merged: [String: [DuplicateFile]] = [:]
        var anyFolderWorked = false
        for folder in folders {
            if Task.isCancelled { return }
            do {
                let result = try await finder.scan(folder: folder) { [weak self] progress in
                    let fraction = progress.fractionCompleted
                    await MainActor.run { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        self.files = .loading(progress: fraction)
                    }
                }
                anyFolderWorked = true
                for group in result.groups {
                    for file in group.files {
                        merged[group.digest, default: []].append(file)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
        if Task.isCancelled { return }
        guard anyFolderWorked else {
            files = .failed("Folder ini nggak bisa dibaca.")
            return
        }
        var sets: [DuplicateSet] = []
        for (digest, groupFiles) in merged {
            var seen: Set<URL> = []
            let unique = groupFiles.filter { seen.insert($0.url).inserted }
            let sorted = unique.sorted { left, right in
                let lm = left.modifiedAt ?? .distantPast
                let rm = right.modifiedAt ?? .distantPast
                if lm != rm { return lm < rm }
                return left.url.path.localizedStandardCompare(right.url.path) == .orderedAscending
            }
            guard sorted.count > 1 else { continue }
            let keeper = sorted[0]
            let bytesEach = FileSizeCalculator.privateSize(of: keeper.url) ?? keeper.size
            sets.append(DuplicateSet(
                id: digest,
                name: keeper.url.lastPathComponent,
                bytesEach: bytesEach,
                files: sorted.map(\.url),
                keep: keeper.url
            ))
        }
        sets.sort { left, right in
            let l = left.bytesEach.saturatedProduct(Int64(max(0, left.files.count - 1)))
            let r = right.bytesEach.saturatedProduct(Int64(max(0, right.files.count - 1)))
            if l != r { return l > r }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        files = .ready(sets)
    }

    private func performPhotoScan() async {
        let folders = photoFolders.filter { isDirectory($0) }
        guard !folders.isEmpty else {
            photos = .failed("Folder foto nggak ketemu.")
            return
        }
        var sets: [DuplicateSet] = []
        for folder in folders {
            if Task.isCancelled { return }
            do {
                let result = try await photoFinder.scan(folder: folder) { [weak self] progress in
                    let fraction: Double? = progress.candidatesFound > 0
                        ? Double(progress.photosAnalyzed) / Double(progress.candidatesFound)
                        : nil
                    await MainActor.run { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        self.photos = .loading(progress: fraction)
                    }
                }
                if Task.isCancelled { return }
                for group in result.groups {
                    guard group.photos.count > 1, let best = Self.bestPhoto(from: group.photos) else { continue }
                    let ordered = [best] + group.photos
                        .filter { $0.url != best.url }
                        .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
                    let bytesEach = FileSizeCalculator.privateSize(of: best.url) ?? best.size
                    sets.append(DuplicateSet(
                        id: "photo|\(group.id.path)",
                        name: best.url.lastPathComponent,
                        bytesEach: bytesEach,
                        files: ordered.map(\.url),
                        keep: best.url
                    ))
                }
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
        if Task.isCancelled { return }
        sets.sort { left, right in
            let l = left.bytesEach.saturatedProduct(Int64(max(0, left.files.count - 1)))
            let r = right.bytesEach.saturatedProduct(Int64(max(0, right.files.count - 1)))
            if l != r { return l > r }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        photos = .ready(sets)
    }

    private static func bestPhoto(from photos: [SimilarPhoto]) -> SimilarPhoto? {
        photos.max { left, right in
            let leftPixels = left.pixelWidth * left.pixelHeight
            let rightPixels = right.pixelWidth * right.pixelHeight
            if leftPixels != rightPixels { return leftPixels < rightPixels }
            if left.size != right.size { return left.size < right.size }
            let leftDate = left.modifiedAt ?? .distantFuture
            let rightDate = right.modifiedAt ?? .distantFuture
            if leftDate != rightDate { return leftDate > rightDate }
            return left.url.path > right.url.path
        }
    }

    public func cancel() {
        filesTask?.cancel()
        photosTask?.cancel()
        filesTask = nil
        photosTask = nil
        if case .loading = files { files = .idle }
        if case .loading = photos { photos = .idle }
    }

    // MARK: - Trash

    public func trash(_ urls: [URL]) async -> CleanResult {
        guard !urls.isEmpty else { return CleanResult() }
        let known = (files.value ?? []) + (photos.value ?? [])
        let trash = trashOperation
        let manager = fileManager
        let result = await gate.run {
            Self.safeTrash(urls, sets: known, trash: trash, fileManager: manager)
        }
        let trashed = Set(result.trashed.keys)
        if !trashed.isEmpty {
            files = Self.updating(files, removing: trashed)
            photos = Self.updating(photos, removing: trashed)
        }
        return result
    }

    /// Runs under `SerialGate`, so two calls can never both decide that a
    /// copy is surplus before either moves one. The check and the Trash move
    /// use the same synchronous serial section.
    private static func safeTrash(
        _ urls: [URL],
        sets: [DuplicateSet],
        trash: (URL) throws -> String?,
        fileManager: FileManager
    ) -> CleanResult {
        var result = CleanResult()
        var failures: [CleanResult.Failure] = []
        let requested = Set(urls)
        var handled: Set<URL> = []

        for set in sets {
            let setRequested = set.files.filter { requested.contains($0) }
            guard !setRequested.isEmpty else { continue }
            handled.formUnion(setRequested)
            let existing = set.files.filter { isRegularFile($0, fileManager: fileManager) }
            for url in setRequested where !existing.contains(url) {
                failures.append(.init(path: url.path, reason: "File sudah nggak ada di lokasi."))
            }
            if setRequested.contains(set.keep), existing.contains(set.keep) {
                failures.append(.init(path: set.keep.path, reason: "Salinan yang selalu disimpan nggak bisa dihapus."))
            }
            var candidates = setRequested.filter { $0 != set.keep && existing.contains($0) }
            guard !candidates.isEmpty else { continue }

            let remaining = existing.filter { !candidates.contains($0) }
            if remaining.isEmpty {
                let survivor = existing.first(where: { $0 == set.keep }) ?? existing.first ?? candidates[0]
                candidates.removeAll { $0 == survivor }
                failures.append(.init(
                    path: survivor.path,
                    reason: "Salinan terakhir nggak boleh dihapus. Awet nyimpen satu salinan."
                ))
            }

            for url in candidates {
                guard isRegularFile(url, fileManager: fileManager) else {
                    failures.append(.init(path: url.path, reason: "File sudah nggak ada di lokasi."))
                    continue
                }
                let bytes = FileSizeCalculator.privateSize(of: url) ?? 0
                do {
                    let destination = try trash(url)
                    result.trashedBytes = result.trashedBytes.saturatedSum(bytes)
                    if let destination {
                        result.trashed[url] = URL(fileURLWithPath: destination)
                    }
                } catch {
                    failures.append(.init(
                        path: url.path,
                        reason: "Gagal memindahkan ke Tempat Sampah: \(error.localizedDescription)"
                    ))
                }
            }
        }
        for url in urls where !handled.contains(url) {
            failures.append(.init(path: url.path, reason: "File ini nggak ada di daftar kembar."))
        }
        result.failures = failures
        return result
    }

    private static func updating(
        _ loadable: Loadable<[DuplicateSet]>,
        removing trashed: Set<URL>
    ) -> Loadable<[DuplicateSet]> {
        guard case .ready(let sets) = loadable else { return loadable }
        let updated = sets.compactMap { set -> DuplicateSet? in
            let remaining = set.files.filter { !trashed.contains($0) }
            guard remaining.count >= 2 else { return nil }
            var copy = set
            copy.files = remaining
            copy.keep = remaining.contains(set.keep) ? set.keep : (remaining.first ?? set.keep)
            return copy
        }
        return .ready(updated)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func isRegularFile(_ url: URL, fileManager: FileManager) -> Bool {
        var info = stat()
        let status: Int32 = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return lstat(path, &info)
        }
        return status == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }
}
