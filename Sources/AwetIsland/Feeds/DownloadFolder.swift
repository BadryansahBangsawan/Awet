import Foundation
import os

/// The Downloads folder. Reads names, sizes and dates only, never what is inside a file.
struct DownloadFolder: DownloadSource {
    var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    /// Running ones first, then this many finished ones.
    static let most = 12

    func scan() async -> DownloadScan {
        guard let folder else { return .missing }
        return await Task.detached(priority: .userInitiated) { Self.scan(folder) }.value
    }

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .fileSizeKey, .addedToDirectoryDateKey, .contentModificationDateKey,
    ]

    static func scan(_ folder: URL) -> DownloadScan {
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            return .denied
        } catch { return .missing }
        let running = found.compactMap(partial)
        // Firefox puts an empty file with the final name beside its partial one.
        let finished = found.compactMap(whole).filter { file in file.bytes != 0 || running.isEmpty }
        return .items(
            running.sorted { $0.added > $1.added } + finished.sorted { $0.added > $1.added }.prefix(most))
    }

    private static func whole(_ url: URL) -> DownloadItem? {
        guard !isPartial(url), let values = try? url.resourceValues(forKeys: keys) else { return nil }
        return DownloadItem(
            url: url, name: url.lastPathComponent, bytes: values.isDirectory == true ? nil : Int64(values.fileSize ?? 0),
            added: values.addedToDirectoryDate ?? values.contentModificationDate ?? .distantPast)
    }

    private static func isPartial(_ url: URL) -> Bool { ["download", "crdownload", "part", "partial"].contains(url.pathExtension.lowercased()) }

    private static func partial(_ url: URL) -> DownloadItem? {
        guard isPartial(url), let values = try? url.resourceValues(forKeys: keys) else { return nil }
        var item = DownloadItem(
            url: url, name: url.deletingPathExtension().lastPathComponent, bytes: Int64(values.fileSize ?? 0),
            added: values.addedToDirectoryDate ?? .distantPast, isRunning: true)
        if values.isDirectory == true {
            // Safari keeps the file and a note about its progress in a folder.
            let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            item.bytes = inside.filter { $0.lastPathComponent != "Info.plist" }
                .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let note = (try? Data(contentsOf: url.appendingPathComponent("Info.plist")))
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            item.total = (note?["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
        }
        return item
    }

    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject { FolderToken(folder, changed) }
}

/// Folder events for as long as it lives. The folder is opened off the main thread: the first time, macOS holds that
/// call until the user has answered its question.
final class FolderToken: Sendable {
    private struct State {
        var source: (any DispatchSourceFileSystemObject)?
        var isOver = false
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(_ folder: URL?, events: DispatchSource.FileSystemEvent = .write, _ changed: @escaping @Sendable () -> Void) {
        guard let folder else { return }
        let state = state
        DispatchQueue.global(qos: .userInitiated).async {
            let file = Darwin.open(folder.path, O_EVTONLY)
            // Gone before it could be watched: whoever asked looks again.
            guard file >= 0 else { return changed() }
            let made = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: events, queue: .global(qos: .utility))
            made.setEventHandler(handler: changed)
            made.setCancelHandler { close(file) }
            made.resume()
            let isOver = state.withLockUnchecked { state in
                if !state.isOver { state.source = made }
                return state.isOver
            }
            // What arrived while the question was open.
            if isOver { made.cancel() } else { changed() }
        }
    }

    deinit {
        state.withLockUnchecked { state in
            state.source?.cancel()
            (state.source, state.isOver) = (nil, true)
        }
    }
}
