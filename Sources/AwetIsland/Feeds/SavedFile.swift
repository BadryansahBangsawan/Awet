import AppKit

/// One small file in Application Support/Awet. Written atomically and one after the other, off the main thread.
/// Without a place it keeps nothing, for tests and pictures.
final class SavedFile: @unchecked Sendable {
    private let place: URL?
    private let queue = DispatchQueue(label: "awet.saved-file", qos: .userInitiated)

    init(_ place: URL?) { self.place = place }

    convenience init(name: String) {
        self.init(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Awet/\(name)"))
    }

    /// nil when there is no file yet. Throws when there is one that cannot be read, so nobody writes over it.
    func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { done in
            queue.async { [place] in
                guard let place, FileManager.default.fileExists(atPath: place.path) else { return done.resume(returning: nil) }
                done.resume(with: Result { try Data(contentsOf: place) })
            }
        }
    }

    func write(_ data: Data) async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.put(data)) } }
    }

    /// Waits until everything is on the disk. For the moment the app quits.
    func writeNow(_ data: Data) -> Bool { queue.sync { put(data) } }

    private func put(_ data: Data) -> Bool {
        guard let place else { return true }
        do {
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: place, options: .atomic)
            return true
        } catch { return false }
    }
}
