import Foundation

/// The ledger on disk. Written seldom, so Awet does not wear the SSD it watches.
struct HistoryFile {
    static let interval: TimeInterval = 600
    let url: URL
    private var savedAt: Date?
    private var saved: Ledger?

    init(folder: URL) {
        url = folder.appendingPathComponent("storage-history.json")
    }

    /// A missing file is a first day. A damaged one is kept beside the new one and counting starts over.
    mutating func load() -> Ledger {
        guard let data = try? Data(contentsOf: url) else { return Ledger() }
        if let ledger = try? JSONDecoder().decode(Ledger.self, from: data) {
            saved = ledger
            return ledger
        }
        let aside = url.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return Ledger()
    }

    /// `force` is for quitting and switching off.
    mutating func save(_ ledger: Ledger, now: Date, force: Bool = false) {
        if ledger == saved { return }
        if !force, let savedAt, now.timeIntervalSince(savedAt) < Self.interval, now >= savedAt { return }
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A failed write (disk full) is tried again at the next interval.
        savedAt = now
        if (try? data.write(to: url, options: .atomic)) != nil { saved = ledger }
    }
}
