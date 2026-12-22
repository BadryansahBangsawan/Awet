import AwetCore
import Foundation

/// Persists the public cleanup history as JSON. Kept small: the newest 200
/// cleanups are enough for the history screen and the ringkas chart.
final class CleanRecordStore {
    static let maxRecords = 200

    static func fileURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Awet/history.json")
    }

    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func load() -> [CleanRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let records = try? decoder.decode([CleanRecord].self, from: data) else { return [] }
        return records.sorted { $0.date > $1.date }
    }

    @discardableResult
    func append(_ record: CleanRecord) -> [CleanRecord] {
        var records = load()
        records.insert(record, at: 0)
        if records.count > Self.maxRecords {
            records.removeLast(records.count - Self.maxRecords)
        }
        write(records)
        return records
    }

    /// Something from this record came back out of the Trash.
    @discardableResult
    func takeBack(_ bytes: Int64, from id: UUID) -> [CleanRecord] {
        var records = load()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return records }
        records[index].trashedBytes = max(0, records[index].trashedBytes - bytes)
        if records[index].trashedBytes == 0, records[index].freedBytes == 0 { records.remove(at: index) }
        write(records)
        return records
    }

    private func write(_ records: [CleanRecord]) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
