import AwetCore
import Foundation

enum HistoryRange: Int, CaseIterable, Identifiable, Sendable {
    case day = 1
    case week = 7
    case month = 30
    case all = 0
    var id: Int { rawValue }

    /// Midnight that opens the range. `all` starts at the first record.
    func since(_ now: Date, calendar: Calendar = .current) -> Date {
        guard self != .all else { return .distantPast }
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1 - rawValue, to: today) ?? today
    }
}

/// Samples turned into a fixed number of points across the chart, so one range can morph into another.
struct HistorySeries: Equatable {
    static let count = 343

    var levels: [Double]
    var limits: [Double]
    /// Part of the width that holds records, 0...1.
    var first: Double
    var last: Double
    var start: Date
    var end: Date
    var samples: [BatterySample]

    var isEmpty: Bool { samples.isEmpty }

    init(range: HistoryRange, samples raw: [BatterySample], now: Date, limit: Int, calendar: Calendar = .current) {
        let since = range.since(now, calendar: calendar)
        let sorted = raw.filter { $0.date >= since }.sorted { $0.date < $1.date }
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let start = range == .all ? sorted.first?.date ?? today : since
        let newest = max(now, sorted.last?.date ?? now)
        let end = range == .all ? max(newest, start.addingTimeInterval(3600)) : tomorrow
        self.samples = sorted
        self.start = start
        self.end = end
        let span = end.timeIntervalSince(start)
        func place(_ date: Date) -> Double { min(1, max(0, date.timeIntervalSince(start) / span)) }
        first = sorted.first.map { place($0.date) } ?? 0
        last = sorted.last.map { place($0.date) } ?? 0

        var levels = [Double](repeating: sorted.first?.level ?? 0, count: Self.count)
        var limits = [Double](repeating: Double(sorted.first?.limit ?? limit), count: Self.count)
        var next = 0
        for i in 0..<Self.count {
            let time = start.addingTimeInterval(span * Double(i) / Double(Self.count - 1))
            while next < sorted.count, sorted[next].date <= time { next += 1 }
            guard !sorted.isEmpty else { continue }
            let before = sorted[max(0, next - 1)]
            let after = sorted[min(sorted.count - 1, next)]
            let gap = after.date.timeIntervalSince(before.date)
            let part = gap > 0 ? min(1, max(0, time.timeIntervalSince(before.date) / gap)) : 0
            levels[i] = before.level + (after.level - before.level) * part
            // Past the last record the limit in force now holds.
            limits[i] = time > (sorted.last?.date ?? time) ? Double(limit) : Double(before.limit)
        }
        self.levels = levels
        self.limits = limits
    }

    func date(at position: Double) -> Date { start.addingTimeInterval(end.timeIntervalSince(start) * position) }
    func position(_ date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }

    /// The record closest to a point of the chart, nil outside the recorded part.
    func sample(at position: Double) -> BatterySample? {
        guard !samples.isEmpty, position >= first - 0.01, position <= last + 0.01 else { return nil }
        let time = date(at: position)
        return samples.min { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }
    }
}
