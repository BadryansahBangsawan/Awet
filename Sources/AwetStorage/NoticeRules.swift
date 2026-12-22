import AwetCore
import Foundation

/// When to interrupt. What was already said is kept in UserDefaults so a relaunch does not repeat it.
struct NoticeRules {
    static let unusualBytes: Int64 = 5_000_000_000
    static let unusualWindow: TimeInterval = 600
    static let unusualQuiet: TimeInterval = 6 * 3600

    private let defaults: UserDefaults
    private var recent: [String: [(date: Date, bytes: Int64)]] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    mutating func budget(disk: String, name: String, written: Int64, budget: Int64?, day: String) -> StorageNotice? {
        let key = "storage.said.budget.\(disk)"
        // Compared, not matched: going west must not bring an earlier day back.
        guard let budget, written > budget, day > (defaults.string(forKey: key) ?? "") else { return nil }
        defaults.set(day, forKey: key)
        return StorageNotice(
            kind: .budget, subject: disk, title: t("Jatah tulis hari ini lewat"),
            body: t("%@ udah ditulis %@ hari ini, jatahnya %@.", name, Fmt.bytes(written), Fmt.bytes(budget)))
    }

    mutating func lowSpace(disk: String, name: String, free: Int64, total: Int64) -> StorageNotice? {
        guard total > 0 else { return nil }
        let key = "storage.said.space.\(disk)"
        let share = Double(free) / Double(total)
        if share > 0.12 { defaults.removeObject(forKey: key) }
        guard share < 0.1, !defaults.bool(forKey: key) else { return nil }
        defaults.set(true, forKey: key)
        return StorageNotice(
            kind: .lowSpace, subject: disk, title: t("Ruang %@ tinggal dikit", name),
            body: t("Sisa %@. SSD lebih awet kalau minimal 10%% kosong.", Fmt.bytes(free)))
    }

    mutating func unusual(app: AppOwner, bytes: Int64, ignored: Bool, now: Date) -> StorageNotice? {
        var window = (recent[app.id] ?? []).filter { now.timeIntervalSince($0.date) < Self.unusualWindow }
        window.append((now, bytes))
        recent[app.id] = window
        let total = window.reduce(0) { $0 + $1.bytes }
        let key = "storage.said.unusual.\(app.id)"
        if ignored || total < Self.unusualBytes { return nil }
        if let said = defaults.object(forKey: key) as? Date, now.timeIntervalSince(said) < Self.unusualQuiet { return nil }
        defaults.set(now, forKey: key)
        recent[app.id] = nil
        return StorageNotice(
            kind: .unusualWriting, subject: app.id, title: t("%@ lagi banyak nulis", app.name),
            body: t("Sekitar %@ dalam 10 menit terakhir.", Fmt.bytes(total)))
    }

    /// Readings further apart than the window say nothing about 10 minutes.
    mutating func forgetRecent() {
        recent = [:]
    }
}
