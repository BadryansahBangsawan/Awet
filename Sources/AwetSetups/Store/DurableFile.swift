import Foundation

/// One JSON file with a version. A write is on the disk when it returns, and the copy from before stays next to it.
struct DurableFile<Value: Codable> {
    private struct Envelope<Body: Codable>: Codable {
        var version: Int
        var body: Body
    }
    private struct VersionOnly: Decodable { var version: Int }

    enum Reading {
        case empty
        case value(Value)
        /// Written by a newer Awet. It must not be overwritten.
        case newer
        /// The file was damaged; this is the copy from before, or nil when that is gone too.
        case damaged(Value?)
    }
    struct WriteFailed: Error {}

    let url: URL
    let version: Int
    private var backup: URL { url.deletingPathExtension().appendingPathExtension("previous.json") }

    func read() -> Reading {
        guard let data = try? Data(contentsOf: url) else {
            guard FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: backup.path) else { return .empty }
            return .damaged(decode(backup))
        }
        if let found = try? JSONDecoder().decode(VersionOnly.self, from: data), found.version > version { return .newer }
        if let value = try? JSONDecoder().decode(Envelope<Value>.self, from: data) { return .value(value.body) }
        return .damaged(decode(backup))
    }

    private func decode(_ url: URL) -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Envelope<Value>.self, from: $0) }?.body
    }

    func write(_ value: Value) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(Envelope(version: version, body: value))
        // Only a readable file may become the copy, so damage never replaces the good one.
        if decode(url) != nil {
            let copy = url.appendingPathExtension("copy")
            try? files.removeItem(at: copy)
            try files.copyItem(at: url, to: copy)
            guard rename(copy.path, backup.path) == 0 else { throw WriteFailed() }
        } else if files.fileExists(atPath: url.path) {
            let kept = url.deletingPathExtension().appendingPathExtension("damaged.json")
            try? files.removeItem(at: kept)
            try? files.copyItem(at: url, to: kept)
        }
        let new = url.appendingPathExtension("new")
        try data.write(to: new)
        let handle = try FileHandle(forUpdating: new)
        // Past the disk's own cache, so the values survive a power cut too.
        if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
        try handle.close()
        guard rename(new.path, url.path) == 0 else { throw WriteFailed() }
    }
}

/// Keeps the elements that can be read when one of them cannot.
struct Salvaged<Element: Codable>: Codable {
    var elements: [Element]
    private struct Maybe: Decodable {
        var element: Element?
        init(from decoder: Decoder) throws { element = try? Element(from: decoder) }
    }
    init(_ elements: [Element]) { self.elements = elements }
    init(from decoder: Decoder) throws {
        elements = try decoder.singleValueContainer().decode([Maybe].self).compactMap(\.element)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(elements)
    }
}
