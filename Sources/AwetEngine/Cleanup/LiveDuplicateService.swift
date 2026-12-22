import AwetCore
import Foundation
import Observation

/// Identical files and similar photos. The finders do the checks: right before
/// each move they compare the copy and the one that stays with what was scanned.
@MainActor
@Observable
public final class LiveDuplicateService: DuplicateService {
    public var files: Loadable<[DuplicateSet]> = .idle
    public var photos: Loadable<[DuplicateSet]> = .idle
    public private(set) var photosAreLimited = false

    private let fileFolders: [URL]
    private let photoFolders: [URL]
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let trashOperation: (URL) throws -> String?
    private let fileFinder: DuplicateFinder
    private let photoFinder: SimilarPhotoFinder
    private let cleanupLog: CleanupLog
    private let historyStore: CleanRecordStore
    private let moved: LockedBox<[URL: MovedFile]>
    private var fileGroups: [DuplicateGroup] = []
    /// The first photo of a group is the one that stays.
    private var photoGroups: [[SimilarPhoto]] = []
    private var filesTask: Task<Void, Never>?
    private var photosTask: Task<Void, Never>?

    private struct MovedFile {
        var bytes: Int64
        var destination: String?
    }

    public convenience init() {
        self.init(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileFolders: [URL]? = nil,
        photoFolders: [URL]? = nil,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        photoLimits: SimilarPhotoScanLimits = .standard,
        trashOperation: @escaping (URL) throws -> String? = systemTrashItem
    ) {
        let home = XcodeBuildMCPDerivedDataSupport.canonicalHomeDirectory(homeDirectory)
        let log = CleanupLog(fileURL: home.appendingPathComponent("Library/Logs/Awet/cleanup.log"))
        let moved = LockedBox<[URL: MovedFile]>([:])
        let trash: (URL) throws -> String? = { url in
            let bytes = FileSizeCalculator.privateSize(of: url) ?? 0
            let destination = try trashOperation(url)
            moved.withLock { $0[url] = MovedFile(bytes: bytes, destination: destination) }
            return destination
        }
        self.fileFolders = fileFolders ?? ["Downloads", "Documents", "Desktop"].map {
            home.appendingPathComponent($0, isDirectory: true)
        }
        self.photoFolders = photoFolders ?? [home.appendingPathComponent("Pictures", isDirectory: true)]
        self.defaults = defaults
        self.fileManager = fileManager
        self.trashOperation = trash
        self.fileFinder = DuplicateFinder(
            cleanupLog: log,
            fileManager: fileManager,
            trashHandler: { _ = try trash($0) },
            exclusions: { CleanupExclusions.paths(in: defaults) }
        )
        self.photoFinder = SimilarPhotoFinder(fileManager: fileManager, limits: photoLimits)
        self.cleanupLog = log
        self.historyStore = CleanRecordStore(fileURL: CleanRecordStore.fileURL(home: home))
        self.moved = moved
    }

    // MARK: - Scanning

    public func scanFiles() async {
        filesTask?.cancel()
        files = .loading(progress: nil)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performFileScan()
        }
        filesTask = task
        await task.value
        if !task.isCancelled { filesTask = nil }
    }

    public func scanPhotos() async {
        photosTask?.cancel()
        photos = .loading(progress: nil)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performPhotoScan()
        }
        photosTask = task
        await task.value
        if !task.isCancelled { photosTask = nil }
    }

    public func cancel() {
        filesTask?.cancel()
        photosTask?.cancel()
        filesTask = nil
        photosTask = nil
        if case .loading = files { files = .idle }
        if case .loading = photos { photos = .idle }
    }

    private func performFileScan() async {
        let folders = fileFolders.filter { isDirectory($0) }
        guard !folders.isEmpty else {
            files = .failed(t("Folder yang mau discan nggak ketemu."))
            return
        }
        do {
            let result = try await fileFinder.scan(folders: folders) { [weak self] progress in
                let fraction = progress.fractionCompleted
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.files = .loading(progress: fraction)
                }
            }
            if Task.isCancelled { return }
            fileGroups = result.groups
            files = .ready(sets(of: fileGroups))
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { files = .failed(t("Folder ini nggak bisa dibaca.")) }
        }
    }

    private func performPhotoScan() async {
        let folders = photoFolders.filter { isDirectory($0) }
        guard !folders.isEmpty else {
            photos = .failed(t("Folder foto nggak ketemu."))
            return
        }
        var groups: [[SimilarPhoto]] = []
        var isLimited = false
        for folder in folders {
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
                isLimited = isLimited || result.isPartial
                groups += result.groups.compactMap { bestFirst($0.photos.filter { !isExcluded($0.url) }) }
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
        if Task.isCancelled { return }
        photoGroups = groups
        photosAreLimited = isLimited
        photos = .ready(sets(of: photoGroups))
    }

    // MARK: - Sets for the screen

    private func sets(of groups: [DuplicateGroup]) -> [DuplicateSet] {
        largestFirst(groups.map { group in
            set(id: group.digest, urls: group.files.map(\.url), size: group.keeper.size)
        })
    }

    private func sets(of groups: [[SimilarPhoto]]) -> [DuplicateSet] {
        largestFirst(groups.map { group in
            set(id: "photo|\(group[0].url.path)", urls: group.map(\.url), size: group[0].size)
        })
    }

    private func set(id: String, urls: [URL], size: Int64) -> DuplicateSet {
        let kept = urls[0]
        return DuplicateSet(
            id: id, name: kept.lastPathComponent, bytesEach: FileSizeCalculator.privateSize(of: kept) ?? size,
            files: urls, keep: kept
        )
    }

    private func largestFirst(_ sets: [DuplicateSet]) -> [DuplicateSet] {
        func weight(_ set: DuplicateSet) -> Int64 {
            set.bytesEach.saturatedProduct(Int64(set.files.count - 1))
        }
        return sets.sorted { left, right in
            if weight(left) != weight(right) { return weight(left) > weight(right) }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    /// Nil when fewer than two are left to compare.
    private func bestFirst(_ photos: [SimilarPhoto]) -> [SimilarPhoto]? {
        let best = photos.max { left, right in
            let leftPixels = left.pixelWidth * left.pixelHeight
            let rightPixels = right.pixelWidth * right.pixelHeight
            if leftPixels != rightPixels { return leftPixels < rightPixels }
            if left.size != right.size { return left.size < right.size }
            let leftDate = left.modifiedAt ?? .distantFuture
            let rightDate = right.modifiedAt ?? .distantFuture
            if leftDate != rightDate { return leftDate > rightDate }
            return left.url.path > right.url.path
        }
        guard photos.count > 1, let best else { return nil }
        return [best] + photos
            .filter { $0.url != best.url }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
    }

    // MARK: - Trash

    public func trash(_ urls: [URL], keeping kept: Set<URL> = []) async -> CleanResult {
        var result = CleanResult()
        // The finders compare every copy with the first of its set, so the chosen one goes in front.
        fileGroups = fileGroups.map { DuplicateGroup(digest: $0.digest, files: keptFirst($0.files, kept, \.url)) }
        photoGroups = photoGroups.map { keptFirst($0, kept, \.url) }
        for url in urls {
            if let reason = await refusal(movingToTrash: url) {
                result.failures.append(.init(path: url.path, reason: reason))
                continue
            }
            guard let file = moved.withLock({ $0.removeValue(forKey: url) }) else { continue }
            result.trashedBytes = result.trashedBytes.saturatedSum(file.bytes)
            if let destination = file.destination { result.trashed[url] = URL(fileURLWithPath: destination) }
            forget(url)
        }
        if result.trashedBytes > 0 {
            historyStore.append(CleanRecord(
                date: Date(), title: t("File kembar"), freedBytes: 0, trashedBytes: result.trashedBytes
            ))
        }
        return result
    }

    private func keptFirst<File>(_ files: [File], _ kept: Set<URL>, _ url: (File) -> URL) -> [File] {
        guard let index = files.firstIndex(where: { kept.contains(url($0)) }), index > 0 else { return files }
        var files = files
        files.insert(files.remove(at: index), at: 0)
        return files
    }

    /// Moves one copy. Returns why not, or nil when it is in the Trash.
    private func refusal(movingToTrash url: URL) async -> String? {
        if let group = fileGroups.first(where: { $0.contains(url) && $0.keeper.url != url }) {
            return await trashFile(url, in: group)
        }
        if let group = photoGroups.first(where: { $0.dropFirst().contains { $0.url == url } }) {
            return await trashPhoto(url, in: group)
        }
        let isKept = fileGroups.contains { $0.keeper.url == url } || photoGroups.contains { $0[0].url == url }
        return isKept
            ? t("Salinan yang selalu disimpan nggak bisa dihapus.")
            : t("File ini nggak ada di daftar kembar.")
    }

    private func trashFile(_ url: URL, in group: DuplicateGroup) async -> String? {
        do {
            let report = try await fileFinder.moveToTrash(group: group, selectedIDs: [url])
            if report.trashedFiles.contains(where: { $0.url == url }) { return nil }
            if report.skippedFiles.contains(url) { return CleanRefusal.excluded.text }
            return CleanRefusal.trashFailed(report.failures.first?.message ?? "").text
        } catch DuplicateFinderError.keeperChanged {
            // The final check runs after the move, so the copy may be gone already.
            return moved.withLock({ $0[url] }) == nil ? Self.keptCopyChanged : nil
        } catch {
            return Self.copyChanged
        }
    }

    private func trashPhoto(_ url: URL, in group: [SimilarPhoto]) async -> String? {
        guard let photo = group.first(where: { $0.url == url }) else { return Self.copyChanged }
        guard !isExcluded(url) else { return CleanRefusal.excluded.text }
        let trash = trashOperation
        do {
            try await photoFinder.moveToTrash(photo, keeping: group[0]) { _ = try trash($0) }
            cleanupLog.record(
                source: "duplicates", category: "Photos", action: .trashed, path: url.path, bytes: photo.size
            )
            return nil
        } catch SimilarPhotoFinderError.keptPhotoChanged {
            return Self.keptCopyChanged
        } catch SimilarPhotoFinderError.photoChanged {
            return Self.copyChanged
        } catch {
            return CleanRefusal.trashFailed(error.localizedDescription).text
        }
    }

    private static var keptCopyChanged: String {
        t("Salinan yang disimpan berubah atau hilang, jadi yang ini nggak dihapus. Scan ulang dulu.")
    }

    private static var copyChanged: String {
        t("File ini berubah atau hilang sejak discan. Scan ulang dulu.")
    }

    private func forget(_ url: URL) {
        fileGroups = fileGroups.compactMap { group in
            let left = group.files.filter { $0.url != url }
            return left.count > 1 ? DuplicateGroup(digest: group.digest, files: left) : nil
        }
        photoGroups = photoGroups.compactMap { group in
            let left = group.filter { $0.url != url }
            return left.count > 1 ? left : nil
        }
        if case .ready = files { files = .ready(sets(of: fileGroups)) }
        if case .ready = photos { photos = .ready(sets(of: photoGroups)) }
    }

    private func isExcluded(_ url: URL) -> Bool {
        CleanupExclusions.excludes(url.path, paths: CleanupExclusions.paths(in: defaults))
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
