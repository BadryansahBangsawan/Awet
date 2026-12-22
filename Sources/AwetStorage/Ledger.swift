import AwetCore
import Foundation

/// Everything that is counted, and the readings it was counted from. Saved as one file so both always agree.
struct Ledger: Codable, Equatable {
    struct Reading: Codable, Equatable {
        var boot: String
        var entry: UInt64
        var written: Int64
        var date: Date
    }
    struct App: Codable, Equatable {
        var name: String
        var bundleID: String?
        var path: String?
        var bytes: Int64
    }
    struct Day: Codable, Equatable {
        var disks: [String: Int64] = [:]
        var apps: [String: App] = [:]
        /// Disk bytes written while processes were being read too; what "Sistem" is worked out from.
        var observed: Int64 = 0
    }

    var days: [String: Day] = [:]
    var readings: [String: Reading] = [:]
    var trim: [String: TrimState] = [:]

    static let keptDays = 90
    /// Past days keep only the apps worth showing, so the file stays small to rewrite.
    static let keptApps = 30
    static let smallestKept: Int64 = 10_000_000

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func date(_ key: String, _ calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Takes one disk counter and adds what was written since the last one to today.
    /// `firstOfRun` is the first reading since Awet started or was switched on.
    mutating func count(
        disk: String, _ counter: DiskCounter, boot: BootInfo, now: Date, calendar: Calendar, firstOfRun: Bool
    ) -> Int64 {
        let previous = readings[disk]
        readings[disk] = Reading(boot: boot.session, entry: counter.entry, written: counter.written, date: now)
        let today = Self.key(now, calendar)
        var bytes: Int64 = 0
        if let previous {
            let sameDay = Self.key(previous.date, calendar) == today
            if previous.boot == boot.session, previous.entry == counter.entry, counter.written >= previous.written {
                // A gap that started on another day while Awet was closed cannot be split between the days.
                if sameDay || !firstOfRun { bytes = counter.written - previous.written }
            } else if sameDay || boot.date >= calendar.startOfDay(for: now) {
                // The counter started again from 0 (restart or replug).
                bytes = counter.written
            }
        }
        days[today, default: Day()].disks[disk, default: 0] += bytes
        return bytes
    }

    mutating func add(app: AppOwner, bytes: Int64, day: String) {
        var row = days[day, default: Day()].apps[app.id] ?? App(name: app.name, bundleID: app.bundleID, path: app.bundleURL?.path, bytes: 0)
        row.bytes += bytes
        days[day, default: Day()].apps[app.id] = row
    }

    mutating func prune(now: Date, calendar: Calendar) {
        guard let oldest = calendar.date(byAdding: .day, value: -(Self.keptDays - 1), to: now) else { return }
        let limit = Self.key(oldest, calendar)
        days = days.filter { $0.key >= limit }
    }

    /// Drops the small rows of finished days; their bytes leave `observed` too, so "Sistem" does not grow.
    mutating func compact(before today: String) {
        for (key, record) in days where key < today {
            let kept = record.apps.filter { $0.value.bytes >= Self.smallestKept }
                .sorted { $0.value.bytes > $1.value.bytes }.prefix(Self.keptApps)
            guard kept.count < record.apps.count else { continue }
            let dropped = record.apps.values.reduce(0) { $0 + $1.bytes } - kept.reduce(0) { $0 + $1.value.bytes }
            days[key]?.apps = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            days[key]?.observed = max(0, record.observed - dropped)
        }
    }

    /// The app rows of a day, largest first, with "Sistem" for what no app accounts for (never below 0).
    func apps(day: String) -> [AppWrite] {
        guard let record = days[day] else { return [] }
        var rows = record.apps.map { id, app in
            AppWrite(id: id, name: app.name, bundleID: app.bundleID, bundleURL: app.path.map { URL(fileURLWithPath: $0) }, bytes: app.bytes)
        }
        let system = max(0, record.observed - record.apps.values.reduce(0) { $0 + $1.bytes })
        if system > 0 { rows.append(AppWrite(id: AppWrite.systemID, name: t("Sistem"), bytes: system)) }
        return rows.filter { $0.bytes > 0 }.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
    }
}

/// Turns two process tables into bytes written per app in between.
struct ProcessCounter {
    private struct Key: Hashable {
        var pid: Int32
        var start: UInt64
    }
    private var written: [Key: Int64] = [:]
    private var takenAt: UInt64?

    var hasBaseline: Bool { takenAt != nil }

    mutating func count(_ table: ProcessTable) -> [(app: AppOwner, bytes: Int64)] {
        var next: [Key: Int64] = [:]
        var apps: [String: (app: AppOwner, bytes: Int64)] = [:]
        for process in table.processes {
            let key = Key(pid: process.pid, start: process.start)
            next[key] = process.written
            let bytes: Int64
            if let old = written[key] {
                bytes = max(0, process.written - old)
            } else if let takenAt, process.start > takenAt {
                // Born since the last reading, so everything it wrote is new.
                bytes = process.written
            } else {
                bytes = 0
            }
            if bytes > 0 { apps[process.owner.id, default: (process.owner, 0)].bytes += bytes }
        }
        written = next
        takenAt = table.takenAt
        return apps.values.sorted { $0.app.id < $1.app.id }
    }
}
