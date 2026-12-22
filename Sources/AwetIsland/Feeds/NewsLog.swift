import Foundation
import Observation

/// The news of today, newest first. Lives in memory only: nothing about the user's projects is written to disk.
@MainActor
@Observable
final class NewsLog {
    struct Entry: Identifiable, Equatable {
        let news: News
        let date: Date
        var id: String { "\(news.id)-\(date.timeIntervalSinceReferenceDate)" }
    }

    private(set) var entries: [Entry] = []
    private static let most = 50

    func add(_ news: [News], at date: Date) {
        for item in news {
            // An agent that asks again replaces its older question.
            if case .needsYou = item { entries.removeAll { $0.news.id == item.id } }
            entries.insert(Entry(news: item, date: date), at: 0)
        }
        if entries.count > Self.most { entries.removeLast(entries.count - Self.most) }
    }

    func today(_ now: Date, calendar: Calendar = .current) -> [Entry] {
        entries.filter { calendar.isDate($0.date, inSameDayAs: now) }
    }

    func clear() { entries = [] }
}
