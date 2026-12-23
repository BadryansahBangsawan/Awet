import AwetCore
import Foundation

/// The user's Trash on this Mac and on connected disks. Only what was counted can be deleted, and nothing that
/// came in later.
struct TrashReader: Sendable {
    /// One thing in the Trash, told apart from a later one with the same name.
    struct Entry: Sendable, Equatable {
        let url: URL
        let bytes: Int64
        let device: Int32
        let file: UInt64
    }

    let folders: [URL]

    /// `~/.Trash`, and the user's own part of `/Volumes/<disk>/.Trashes`.
    static func folders(home: URL) -> [URL] {
        let own = home.appendingPathComponent(".Trash", isDirectory: true)
        // A disk belongs to the user of this Mac, never to the home folder of a test.
        guard home.resolvingSymlinksInPath() == FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath() else { return [own] }
        let disks = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return [own] + disks.filter { $0.path.hasPrefix("/Volumes/") }.map { $0.appendingPathComponent(".Trashes/\(getuid())", isDirectory: true) }
    }

    /// Nil when no Trash can be read, which is not the same as empty.
    func read() -> [Entry]? {
        var isReadable = false
        var urls: [URL] = []
        for folder in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            isReadable = true
            urls += names.filter { $0 != ".DS_Store" }.sorted().map { folder.appendingPathComponent($0) }
        }
        guard isReadable else { return nil }
        return urls.compactMap { url in
            Self.identity(url).map { Entry(url: url, bytes: FileSizeCalculator.measure(url).bytes, device: $0.device, file: $0.file) }
        }
    }

    func delete(_ entries: [Entry], use: OpenFiles) -> CleanResult {
        var result = CleanResult()
        for entry in entries {
            // Gone, or something else took its name.
            guard let now = Self.identity(entry.url), now.device == entry.device, now.file == entry.file,
                  folders.contains(where: { $0.path == entry.url.deletingLastPathComponent().path }) else { continue }
            if let holder = use.holder(of: entry.url.path) {
                result.failures.append(.init(path: entry.url.path, reason: CleanRefusal.inUse(holder).text))
                continue
            }
            do {
                try ReadOnlyRemoval.remove(entry.url)
                result.freedBytes = result.freedBytes.saturatedSum(entry.bytes)
            } catch {
                result.failures.append(.init(path: entry.url.path, reason: CleanRefusal.deleteFailed(error.localizedDescription).text))
            }
        }
        return result
    }

    private static func identity(_ url: URL) -> (device: Int32, file: UInt64)? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? (info.st_dev, info.st_ino) : nil
    }
}
