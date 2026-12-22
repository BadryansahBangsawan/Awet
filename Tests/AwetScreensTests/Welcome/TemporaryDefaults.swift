import Foundation

extension UserDefaults {
    /// Empty defaults for one test. A path as the suite name keeps the file out of the real ~/Library/Preferences.
    static func temporary() -> UserDefaults? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("awet-test-\(UUID().uuidString)")
        return UserDefaults(suiteName: file.path)
    }
}
