import AwetCore
import Foundation
import Observation

/// Holds what is under the finger until the service has it, so the water follows at once and nothing is sent twice.
@MainActor
@Observable
final class ScheduleModel {
    /// Rules changed but not yet saved.
    private(set) var draft: [UUID: ChargeRule] = [:]
    private(set) var draftLimit: Int?
    private(set) var isSaving = false
    @ObservationIgnored let battery: any BatteryService

    init(battery: any BatteryService) { self.battery = battery }

    var rules: [ChargeRule] { battery.rules.map { draft[$0.id] ?? $0 } }
    var fallback: Int { draftLimit ?? battery.settings.limit }

    func segments(day: Int) -> [ScheduleMath.Segment] { ScheduleMath.segments(rules, day: day, fallback: fallback) }

    func setLimit(_ segment: ScheduleMath.Segment, to limit: Int) {
        if let rule = rules.first(where: { $0.id == segment.ruleID }) {
            draft[rule.id] = ScheduleMath.limited(rule, to: limit)
        } else {
            draftLimit = limit
        }
    }

    /// `index` is the segment that starts at the edge.
    func moveEdge(day: Int, index: Int, to minute: Int) {
        let segments = segments(day: day)
        guard segments.indices.contains(index), index > 0 else { return }
        for rule in ScheduleMath.moveEdge(rules, between: segments[index - 1], and: segments[index], to: minute) {
            draft[rule.id] = rule
        }
    }

    func commit() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        // Changes made while saving are picked up by the next turn of the loop.
        while !draft.isEmpty || draftLimit != nil {
            let rules = draft
            let limit = draftLimit
            for rule in rules.values where battery.rules.first(where: { $0.id == rule.id }) != rule {
                await battery.save(rule: rule)
            }
            if let limit, limit != battery.settings.limit {
                var settings = battery.settings
                settings.limit = limit
                await battery.apply(settings)
            }
            for (id, rule) in rules where draft[id] == rule { draft[id] = nil }
            if draftLimit == limit { draftLimit = nil }
        }
    }
}
