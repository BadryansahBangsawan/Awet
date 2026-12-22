import AwetCore
import Foundation

/// The numbers behind the SSD page.
enum SSDFacts {
    static let gigabyte = 1e9
    static let budgetStep = 10.0
    static let budgetLimit = 5_000.0

    /// Life left, 0...100.
    static func lifeLeft(_ health: SSDHealth) -> Int { min(100, max(0, 100 - health.percentUsed)) }

    static func isSpareLow(_ health: SSDHealth) -> Bool { health.sparePercent < health.spareThresholdPercent }

    /// The most serious thing the SSD says about itself.
    static func warning(_ health: SSDHealth) -> String? {
        if isSpareLow(health) { return t("Cadangan tipis") }
        if health.criticalWarning { return t("SSD ngasih peringatan") }
        if health.mediaErrors > 0 { return t("Ada data yang rusak") }
        return health.isWorn ? t("Umur tinggal dikit") : nil
    }

    /// Its whole life in one line.
    static func record(_ health: SSDHealth) -> String {
        t("Total ditulis %@. Nyala %@ jam, %@ kali mati mendadak, %@ data rusak.", text(health.bytesWritten),
          Fmt.number(Double(health.powerOnHours)), Fmt.number(Double(health.unsafeShutdowns)), Fmt.number(Double(health.mediaErrors)))
    }

    /// Gigabytes the written tank holds. A budget of 200 sits at 76 %, as drawn.
    static func tankScale(budget: Int64?, written: Int64) -> Double {
        let top = budget.map { Double($0) } ?? Double(written)
        return max(200 / 0.76, top / gigabyte / 0.9)
    }

    /// A budget in whole steps; below the lowest step there is none.
    static func budget(gigabytes: Double) -> Int64? {
        let value = (gigabytes / budgetStep).rounded() * budgetStep
        return value < budgetStep ? nil : Int64(min(budgetLimit, value) * gigabyte)
    }

    static func stepped(_ budget: Int64?, by steps: Int) -> Int64? {
        self.budget(gigabytes: Double(budget ?? 0) / gigabyte + Double(steps) * budgetStep)
    }

    /// Water of an app's jar: the biggest writer is almost full.
    static func jarLevel(_ bytes: Int64, largest: Int64) -> Double {
        largest > 0 ? 10 + 62 * Double(max(0, bytes)) / Double(largest) : 10
    }

    /// Up to `count` apps, largest first. The system row only fills a place no app takes.
    static func topApps(_ apps: [AppWrite], count: Int = 4) -> [AppWrite] {
        let sorted = apps.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let named = Array(sorted.filter { !$0.isSystem }.prefix(count))
        return named.count < count ? named + sorted.filter(\.isSystem) : named
    }

    static func days(_ count: Int) -> String { count == 1 ? t("1 hari") : t("%@ hari", "\(count)") }

    static func usedPercent(total: Int64, free: Int64?) -> Double {
        guard let free, total > 0 else { return 0 }
        return min(100, max(0, 100 * (1 - Double(free) / Double(total))))
    }

    /// Bytes as shown. Nothing written reads "0 GB", not "0 KB".
    static func size(_ bytes: Int64) -> (value: String, unit: String) { bytes <= 0 ? ("0", "GB") : Fmt.size(bytes) }
    static func text(_ bytes: Int64) -> String { let s = size(bytes); return "\(s.value) \(s.unit)" }

    /// One slot per calendar day, `days` long and ending on the last recorded day. Days without a record are nil.
    static func slots(_ history: [StorageDay], days: Int, calendar: Calendar = .current) -> [(date: Date, day: StorageDay?)] {
        guard let last = history.last?.date else { return [] }
        let byDate = Dictionary(history.map { (calendar.startOfDay(for: $0.date), $0) }) { _, new in new }
        return (0..<days).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: last)).map { ($0, byDate[$0]) }
        }
    }

    /// Writes of every app added over the days, largest first.
    static func totals(_ days: [StorageDay]) -> [AppWrite] {
        var sum: [String: AppWrite] = [:]
        for app in days.flatMap(\.apps) {
            if var known = sum[app.id] {
                known.bytes += app.bytes
                sum[app.id] = known
            } else {
                sum[app.id] = app
            }
        }
        return sum.values.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }
}
