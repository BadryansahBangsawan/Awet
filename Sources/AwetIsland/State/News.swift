import AwetCore
import Foundation

/// The only things that make the closed island grow.
enum News: Equatable, Identifiable {
    case needsYou(AgentSession)
    case cutoffFailed
    case finished(AgentSession, worked: TimeInterval)
    case quotaLow(AgentTool, remaining: Double, resetsAt: Date?)
    case timerDone(minutes: Int)
    case watched(WatchNews)

    var id: String {
        switch self {
        case .needsYou(let s): "needs-\(s.id)"
        case .cutoffFailed: "cutoff"
        case .finished(let s, _): "done-\(s.id)"
        case .quotaLow(let tool, _, _): "quota-\(tool.rawValue)"
        case .timerDone: "timer"
        case .watched(let news): "watch-\(news.id)"
        }
    }

    /// Seconds before the island closes again by itself.
    var stay: TimeInterval {
        switch self {
        case .needsYou, .cutoffFailed: 14
        case .finished: 6
        case .quotaLow: 8
        case .watched: 10
        case .timerDone: 20
        }
    }

    var rank: Int {
        switch self {
        case .needsYou: 0
        case .cutoffFailed: 1
        case .timerDone: 2
        case .watched: 3
        case .finished: 4
        case .quotaLow: 5
        }
    }

    /// False once the reason is gone, so an answered question disappears at once.
    func stillHolds(_ facts: CompanionFacts) -> Bool {
        switch self {
        case .needsYou(let s): facts.waiting.contains { $0.id == s.id }
        case .cutoffFailed: facts.phase == .stillCharging
        default: true
        }
    }

    /// What is new between two readings, most urgent first. Without an earlier reading only things that wait for the
    /// user count: a session that was already finished, or a quota that was already low, is not news.
    static func detect(from old: CompanionFacts?, to new: CompanionFacts, now: Date) -> [News] {
        var news: [News] = []
        let before = Dictionary((old?.sessions ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for session in new.sessions {
            let was = before[session.id]
            if session.state == .needsYou, was?.state != .needsYou { news.append(.needsYou(session)) }
            if session.state == .done, let was, was.state != .done {
                news.append(.finished(session, worked: max(0, now.timeIntervalSince(was.since))))
            }
        }
        if new.phase == .stillCharging, old?.phase != .stillCharging { news.append(.cutoffFailed) }
        for quota in new.quotas {
            guard let left = quota.lowest, left <= Quota.low,
                let earlier = old?.quotas.first(where: { $0.tool == quota.tool })?.lowest, earlier > Quota.low
            else { continue }
            let window = quota.session?.remaining == left ? quota.session : quota.weekly
            news.append(.quotaLow(quota.tool, remaining: left, resetsAt: window?.resetsAt))
        }
        return news.sorted { $0.rank < $1.rank }
    }
}
