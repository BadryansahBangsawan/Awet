import Foundation
@testable import AwetEngine

/// Preferences that live only as long as the test, so nothing is written to the home folder.
/// Locked, because the engine also reads them away from the main actor.
final class MemoryDefaults: UserDefaults {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    override func object(forKey name: String) -> Any? { lock.withLock { values[name] } }
    override func set(_ value: Any?, forKey name: String) { lock.withLock { values[name] = value } }
    override func set(_ value: Bool, forKey name: String) { lock.withLock { values[name] = value } }
    override func set(_ value: Int, forKey name: String) { lock.withLock { values[name] = value } }
    override func set(_ value: Double, forKey name: String) { lock.withLock { values[name] = value } }
    override func removeObject(forKey name: String) { lock.withLock { values[name] = nil } }
    override func dictionaryRepresentation() -> [String: Any] { lock.withLock { values } }
}

extension CleanupLog {
    /// A log in the temporary folder, so no test writes into the real one.
    static var test: CleanupLog {
        CleanupLog(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("awet-test-cleanup.log"))
    }
}
