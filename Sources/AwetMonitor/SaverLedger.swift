import Foundation

/// The processes Awet has slowed, on disk, so a crash or a kill does not leave them slow.
struct SaverLedger {
    struct Entry: Codable, Equatable {
        var pid: Int32
        var start: ProcessStart
        var bundleID: String
        var appPath: String
    }

    let file: URL

    func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    func save(_ entries: [Entry]) throws {
        let files = FileManager.default
        guard !entries.isEmpty else {
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
            return
        }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }
}
