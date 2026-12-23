import AwetCore
import Foundation

/// The three things below the tanks, most urgent first.
enum AttentionItem: Equatable, Identifiable {
    case helperMissing
    case diskAccess
    case cutoffFailed
    /// Plugged in, and nothing goes into the battery because the user closed its tap.
    case tapClosed
    case updates([AppInfo])
    case rule(ChargeRule, isActive: Bool)
    case protection(ProtectionCheck)
    // Shown only when nothing else needs a place.
    case health(Double)
    case snapshots(Int)
    case allUpToDate

    var id: String {
        switch self {
        case .helperMissing: "helper"
        case .diskAccess: "disk"
        case .cutoffFailed: "cutoff"
        case .tapClosed: "tap"
        case .updates: "updates"
        case .rule: "rule"
        case .protection(let check): "protection.\(check.kind.rawValue)"
        case .health: "health"
        case .snapshots: "snapshots"
        case .allUpToDate: "current"
        }
    }

    @MainActor
    static func top(_ services: AppServices, count: Int = 3) -> [AttentionItem] {
        var list: [AttentionItem] = []
        let status = services.battery.status
        if status?.phase == .stillCharging { list.append(.cutoffFailed) }
        if status?.phase == .adapterOnly { list.append(.tapClosed) }
        if status?.phase == .helperMissing { list.append(.helperMissing) }
        if !services.cleanup.hasDiskAccess { list.append(.diskAccess) }
        let found = services.apps.updates.value
        let waiting = (found ?? []).filter { $0.state != .done }.map(\.app)
        if !waiting.isEmpty { list.append(.updates(waiting)) }
        if let status, let next = nextRule(services.battery.rules, after: status.reading.date) { list.append(next) }
        for check in services.system.protection where check.state == .attention && check.kind != .diskAccess {
            list.append(.protection(check))
        }
        if let status { list.append(.health(status.reading.healthPercent)) }
        if services.system.snapshotCount > 0 { list.append(.snapshots(services.system.snapshotCount)) }
        // Only a finished check may say there is nothing new.
        if found != nil, waiting.isEmpty { list.append(.allUpToDate) }
        return Array(list.prefix(count))
    }

    /// The next rule that starts within a day, or the one running when nothing else follows.
    static func nextRule(_ rules: [ChargeRule], after date: Date) -> AttentionItem? {
        let now = ChargeRule.minute(date), today = ChargeRule.weekday(date), tomorrow = today % 7 + 1
        let coming = rules.filter(\.enabled).compactMap { rule -> (ChargeRule, Int)? in
            if rule.days.contains(today), rule.startMinute > now { return (rule, rule.startMinute - now) }
            if rule.days.contains(tomorrow), rule.startMinute <= now { return (rule, rule.startMinute + 1440 - now) }
            return nil
        }
        if let next = coming.min(by: { $0.1 < $1.1 })?.0 { return .rule(next, isActive: false) }
        return rules.active(at: date).map { .rule($0, isActive: true) }
    }
}

extension ChargeRule {
    /// A trip must be full before it ends; other rules begin at their start.
    var goalMinute: Int { place == .travel ? endMinute : startMinute }
}
