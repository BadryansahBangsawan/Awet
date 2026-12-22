import AppKit
import Observation

struct ShelfFile: Identifiable, Equatable, Sendable {
    var url: URL
    var isFolder = false
    var isMissing = false
    var id: URL { url }
}

/// Files the user put down for a moment. Only the way to them is kept: nothing is copied, moved or deleted.
@MainActor
@Observable
final class ShelfModel: PageFeed {
    static let most = 40
    private struct Place: Codable, Sendable {
        var path: String
        /// Finds the file again after it was renamed or moved.
        var bookmark: Data?
    }

    private(set) var files: [ShelfFile] = []
    private(set) var isLoaded = false
    /// Files hang above the island right now.
    var isInviting = false
    @ObservationIgnored private var places: [URL: Place] = [:]
    @ObservationIgnored private let saved: SavedFile
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false

    init(saved: SavedFile = SavedFile(name: "rak.json"), fixed: [ShelfFile]? = nil) {
        self.saved = saved
        if let fixed { (files, isLoaded) = (fixed, true) }
    }

    var isListening: Bool { isOpen }
    var usable: [URL] { files.filter { !$0.isMissing }.map(\.url) }

    func start() {
        guard !isOpen else { return }
        isOpen = true
        then { await $0.refresh() }
    }

    func stop() { isOpen = false }

    /// Changes happen one after the other, so a drop during loading is not lost.
    private func then(_ step: @escaping @MainActor (ShelfModel) async -> Void) {
        let before = work
        work = Task { [weak self] in
            await before?.value
            if let self { await step(self) }
        }
    }

    private func load() async {
        guard !isLoaded else { return }
        let data = try? await saved.read()
        let found = data.flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
        await show(found)
        isLoaded = true
    }

    private func refresh() async {
        if isLoaded { await show(files.compactMap { places[$0.url] }) } else { await load() }
    }

    private func show(_ list: [Place]) async {
        let now = await Task.detached(priority: .userInitiated) { list.map { (Self.find($0), $0) } }.value
        places = Dictionary(now.map { ($0.0.url, $0.1) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<URL>()
        files = now.map(\.0).filter { seen.insert($0.url).inserted }
    }

    private nonisolated static func find(_ place: Place) -> ShelfFile {
        var url = URL(fileURLWithPath: place.path), stale = false
        if let mark = place.bookmark, let found = try? URL(resolvingBookmarkData: mark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) {
            url = found.standardizedFileURL
        }
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !url.pathComponents.contains(".Trash")
        return ShelfFile(url: url, isFolder: isFolder.boolValue && url.pathExtension.isEmpty, isMissing: !exists)
    }

    func add(_ urls: [URL]) {
        then { shelf in
            await shelf.load()
            let made = await Task.detached(priority: .userInitiated) {
                urls.map(\.standardizedFileURL).map { Place(path: $0.path, bookmark: try? $0.bookmarkData(options: .minimalBookmark)) }
            }.value
            let old = shelf.files.compactMap { shelf.places[$0.url] }
            await shelf.show(Array((made + old).prefix(Self.most)))
            await shelf.save()
        }
    }

    func remove(_ file: ShelfFile) {
        then { shelf in
            shelf.files.removeAll { $0.id == file.id }
            shelf.places[file.url] = nil
            await shelf.save()
        }
    }

    func clear() {
        then { shelf in
            await shelf.load()
            (shelf.files, shelf.places) = ([], [:])
            await shelf.save()
        }
    }

    private func save() async {
        if let data = try? JSONEncoder().encode(files.compactMap { places[$0.url] }) { _ = await saved.write(data) }
    }

    func open(_ file: ShelfFile) { if !file.isMissing { NSWorkspace.shared.open(file.url) } }
}
