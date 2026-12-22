import Foundation

/// Preferences that live only as long as the test, so nothing is written to the home folder.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey name: String) -> Any? { values[name] }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
    override func set(_ value: Bool, forKey name: String) { values[name] = value }
    override func set(_ value: Int, forKey name: String) { values[name] = value }
    override func set(_ value: Double, forKey name: String) { values[name] = value }
    override func removeObject(forKey name: String) { values[name] = nil }
}
