import AwetCore
import Foundation

/// The weekly schedule and the last slot that was used, both kept on disk: a
/// slot that passed while the app was closed runs after the next start.
struct CleanScheduleStore {
    static let scheduleKey = "awet.cleanup.schedule"
    static let lastUsedKey = "awet.cleanup.schedule.lastUsed"

    let defaults: UserDefaults
    let calendar: Calendar

    func load(now: Date) -> CleanSchedule {
        guard let data = defaults.data(forKey: Self.scheduleKey),
              let schedule = try? JSONDecoder().decode(CleanSchedule.self, from: data) else { return CleanSchedule() }
        if defaults.object(forKey: Self.lastUsedKey) == nil { markUsed(now: now) }
        return normalized(schedule)
    }

    /// A changed schedule counts from now, so it never runs on the spot.
    func save(_ schedule: CleanSchedule, now: Date) -> CleanSchedule {
        let schedule = normalized(schedule)
        if let data = try? JSONEncoder().encode(schedule) { defaults.set(data, forKey: Self.scheduleKey) }
        markUsed(now: now)
        return schedule
    }

    func markUsed(now: Date) {
        defaults.set(now, forKey: Self.lastUsedKey)
    }

    func isDue(_ schedule: CleanSchedule, now: Date) -> Bool {
        guard let lastUsed = defaults.object(forKey: Self.lastUsedKey) as? Date else { return false }
        let slot = DateComponents(
            hour: schedule.minute / 60, minute: schedule.minute % 60, second: 0, weekday: schedule.weekday % 7 + 1
        )
        guard let next = calendar.nextDate(after: lastUsed, matching: slot, matchingPolicy: .nextTime) else { return false }
        return now >= next
    }

    private func normalized(_ schedule: CleanSchedule) -> CleanSchedule {
        var copy = schedule
        copy.weekday = min(max(schedule.weekday, 1), 7)
        copy.minute = min(max(schedule.minute, 0), 23 * 60 + 59)
        return copy
    }
}
