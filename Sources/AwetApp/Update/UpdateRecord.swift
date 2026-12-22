import Foundation

/// The last update check that finished. Sparkle's own date also moves when a check fails, so "Terbaru" never rests on it.
struct UpdateRecord {
    var defaults: UserDefaults
    private static let checkedKey = "update.checkedAt"
    private static let foundKey = "update.found"

    var checkedAt: Date? { defaults.object(forKey: Self.checkedKey) as? Date }

    /// The newer version that check found, unless it is the one running now.
    func found(running: String) -> String? {
        let version = defaults.string(forKey: Self.foundKey)
        return version == running ? nil : version
    }

    func finished(found: String?, at date: Date) {
        defaults.set(date, forKey: Self.checkedKey)
        defaults.set(found, forKey: Self.foundKey)
    }

    func skip() { defaults.removeObject(forKey: Self.foundKey) }
}
