import AwetCore
import AwetUI
import Foundation

/// News of the cooler, worded by whoever tells it.
public struct CoolerNews: Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String?
    public var icon: IconName
    /// The cooler may still be cold.
    public var isTrouble: Bool
    public init(id: String, title: String, detail: String? = nil, icon: IconName, isTrouble: Bool = false) {
        (self.id, self.title, self.detail, self.icon, self.isTrouble) = (id, title, detail, icon, isTrouble)
    }
    /// Both lines in one, for a macOS notification.
    public var body: String { detail.map { "\(title). \($0)" } ?? title }
}

/// The only things that make the closed island grow.
enum News: Equatable, Identifiable {
    case needsYou(AgentSession)
    case cutoffFailed
    /// Plugged in, but the battery gets nothing: its tap is still closed.
    case tapClosed(percent: Int)
    case finished(AgentSession, worked: TimeInterval)
    case quotaLow(AgentTool, remaining: Double, resetsAt: Date?)
    case timerDone(minutes: Int)
    case watched(WatchNews)
    /// From the storage engine, which words it itself.
    case ssd(StorageNotice)
    case ejected(disk: String, name: String)
    case offer(SetupOffer, symbol: String)
    case cooler(CoolerNews)
    /// Another song began.
    case song(Track)
    /// What the ears get now, 0...1.
    case volume(Double)

    var id: String {
        switch self {
        case .needsYou(let s): "needs-\(s.id)"
        case .cutoffFailed: "cutoff"
        case .tapClosed: "tap"
        case .finished(let s, _): "done-\(s.id)"
        case .quotaLow(let tool, _, _): "quota-\(tool.rawValue)"
        case .timerDone: "timer"
        case .watched(let news): "watch-\(news.id)"
        case .ssd(let notice): "\(notice.kind.rawValue)-\(notice.subject)"
        case .ejected(let disk, _): "ejected-\(disk)"
        case .offer(let offer, _): "offer-\(offer.id)"
        case .cooler(let news): "cooler-\(news.id)"
        case .song: "song"
        case .volume: "volume"
        }
    }

    /// Seconds before the island closes again by itself.
    var stay: TimeInterval {
        switch self {
        case .needsYou, .cutoffFailed, .tapClosed: 14
        case .finished: 6
        case .quotaLow: 8
        case .watched, .ssd: 10
        case .ejected: 8
        case .cooler(let news): news.isTrouble ? 14 : 10
        case .timerDone: 20
        // Until it is answered, expires or gives way to other news.
        case .offer: .infinity
        case .song: 4
        case .volume: 1.6
        }
    }

    var rank: Int {
        switch self {
        case .needsYou: 0
        case .cutoffFailed: 1
        case .timerDone, .ejected, .tapClosed: 2
        case .cooler(let news): news.isTrouble ? 1 : 3
        case .ssd, .watched: 3
        case .finished: 4
        case .quotaLow: 5
        case .offer: 6
        case .song, .volume: 7
        }
    }

    /// A bubble with buttons that leaves by itself: nothing waits for the answer.
    var isPassing: Bool {
        switch self {
        case .ssd, .ejected, .cooler: true
        default: false
        }
    }

    /// Only for the eye that is there: see `IslandModel.glance`.
    var isGlance: Bool {
        switch self {
        case .song, .volume: true
        default: false
        }
    }

    /// The island page that shows the same thing.
    var page: IslandPage? {
        switch self {
        case .needsYou, .finished, .quotaLow: .agent
        case .cutoffFailed, .tapClosed: .battery
        case .timerDone: .timer
        case .watched: .watch
        case .song: .music
        case .volume: .sound
        case .ssd, .ejected, .offer, .cooler: nil
        }
    }

    /// False once the reason is gone, so an answered question disappears at once.
    func stillHolds(_ facts: CompanionFacts) -> Bool {
        switch self {
        case .needsYou(let s): facts.waiting.contains { $0.id == s.id }
        case .cutoffFailed: facts.phase == .stillCharging
        case .tapClosed: facts.phase == .adapterOnly
        case .offer(let offer, _): facts.offers.contains { $0.offer.id == offer.id }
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
        if let disk = new.ejected, let old, old.ejected != disk { news.append(.ejected(disk: disk.diskID, name: disk.name)) }
        return news.sorted { $0.rank < $1.rank }
    }
}

/// News waiting for its turn, most urgent first and in the order it came otherwise.
struct NewsQueue {
    private(set) var items: [News] = []

    /// A newer telling of the same thing replaces the older one.
    mutating func add(_ news: [News]) {
        for item in news {
            items.removeAll { $0.id == item.id }
            items.insert(item, at: items.firstIndex { $0.rank > item.rank } ?? items.endIndex)
        }
    }

    /// Takes the first that may be told now. News whose reason is gone is dropped on the way.
    mutating func next(holding facts: CompanionFacts, where allowed: (News) -> Bool = { _ in true }) -> News? {
        drop { !$0.stillHolds(facts) }
        guard let index = items.firstIndex(where: allowed) else { return nil }
        return items.remove(at: index)
    }

    mutating func drop(_ gone: (News) -> Bool) { items.removeAll(where: gone) }
}
