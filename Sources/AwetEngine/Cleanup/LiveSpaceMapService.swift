import AppKit
import AwetCore
import Foundation
import Observation

/// Public space map. Scans a folder off the main actor, cancels the previous
/// scan when another folder opens, and clamps the bubble count to 12 by
/// merging the small rest into one "Lainnya" node.
@MainActor
@Observable
public final class LiveSpaceMapService: SpaceMapService {
    public var root: URL
    public var nodes: Loadable<[SpaceNode]> = .idle

    private let scanOverride: (@Sendable (URL, @escaping @Sendable (StorageScanProgress) -> Void) async throws -> StorageScanResult)?
    private let revealHandler: (URL) -> Void
    private var task: Task<Void, Never>?
    private var generation = UUID()

    public convenience init() {
        self.init(root: URL(fileURLWithPath: "/", isDirectory: true))
    }

    public convenience init(root: URL) {
        self.init(
            root: root,
            scanOverride: nil,
            revealHandler: { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }
        )
    }

    init(
        root: URL,
        scanOverride: (@Sendable (URL, @escaping @Sendable (StorageScanProgress) -> Void) async throws -> StorageScanResult)?,
        revealHandler: @escaping (URL) -> Void
    ) {
        self.root = root.standardizedFileURL
        self.scanOverride = scanOverride
        self.revealHandler = revealHandler
    }

    public func open(_ url: URL) async {
        let target = url.standardizedFileURL
        root = target
        let currentGeneration = UUID()
        generation = currentGeneration
        task?.cancel()
        nodes = .loading(progress: nil)
        let override = scanOverride
        let newTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result: StorageScanResult
                if let override {
                    result = try await override(target) { _ in }
                } else {
                    result = try await StorageExplorer().scan(at: target) { _ in }
                }
                if Task.isCancelled { return }
                let built = Self.makeNodes(from: result, root: target)
                await MainActor.run { [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    self.nodes = .ready(built)
                }
            } catch is CancellationError {
                // A newer open owns the loading state now.
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    self.nodes = .failed(t("Folder ini nggak bisa dibaca."))
                }
            }
        }
        task = newTask
        // The page that asked is gone: stop reading the disk.
        await withTaskCancellationHandler { await newTask.value } onCancel: { newTask.cancel() }
        if Task.isCancelled, generation == currentGeneration { nodes = .idle }
    }

    public func reveal(_ url: URL) {
        revealHandler(url)
    }

    // MARK: - Nodes

    nonisolated private static func makeNodes(from result: StorageScanResult, root: URL) -> [SpaceNode] {
        let sorted = result.entries.sorted { left, right in
            if left.allocatedSize != right.allocatedSize { return left.allocatedSize > right.allocatedSize }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        var nodes: [SpaceNode] = []
        if sorted.count > 12 {
            let visible = sorted.prefix(11)
            let rest = sorted.dropFirst(11)
            nodes = visible.map { makeNode(entry: $0) }
            let restBytes = rest.reduce(Int64(0)) { $0.saturatedSum($1.allocatedSize) }
            nodes.append(SpaceNode(
                url: root,
                name: t("Lainnya"),
                bytes: restBytes,
                kind: .other,
                canOpen: false
            ))
        } else {
            nodes = sorted.map { makeNode(entry: $0) }
        }
        return nodes.sorted { left, right in
            if left.bytes != right.bytes { return left.bytes > right.bytes }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    nonisolated private static func makeNode(entry: StorageEntry) -> SpaceNode {
        let kind = kind(for: entry)
        let canOpen = (entry.isDirectory || entry.isPackage) && kind != .system
        return SpaceNode(
            url: entry.url,
            name: entry.name,
            bytes: entry.allocatedSize,
            kind: kind,
            canOpen: canOpen
        )
    }

    nonisolated private static func kind(for entry: StorageEntry) -> SpaceNode.Kind {
        let url = entry.url
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if url.path == "/System" || url.path.hasPrefix("/System/")
            || url.path == "/Library" || url.path.hasPrefix("/Library/") {
            return .system
        }
        if url.path == "/Applications" || ext == "app" || name == "applications" || name == "apps" {
            return .apps
        }
        if ["photos", "pictures", "foto", "images"].contains(name)
            || ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "tif", "raw", "dng", "webp"].contains(ext) {
            return .photos
        }
        if ["videos", "movies", "video", "film"].contains(name)
            || ["mp4", "mov", "m4v", "mkv", "avi", "webm"].contains(ext) {
            return .video
        }
        if ["music", "musik", "audio"].contains(name)
            || ["mp3", "m4a", "wav", "flac", "aac", "aiff"].contains(ext) {
            return .music
        }
        if ["documents", "dokumen", "docs"].contains(name)
            || ["pdf", "doc", "docx", "txt", "rtf", "pages", "numbers", "key", "xls", "xlsx", "ppt", "pptx", "md", "csv"].contains(ext) {
            return .documents
        }
        if entry.isDirectory || entry.isPackage { return .folder }
        return .other
    }
}
