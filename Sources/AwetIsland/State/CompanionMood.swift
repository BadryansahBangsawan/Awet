import AwetCore
import Foundation

/// What the island and the mascot need to know, read from the services in one go so changes can be compared.
struct CompanionFacts: Equatable {
    var sessions: [AgentSession] = []
    var quotas: [AgentQuota] = []
    var chatTool: AgentTool = .claudeCode
    var phase: ChargePhase?
    var isCleaning = false
    /// Setups waiting for a yes or a no.
    var offers: [Offered] = []
    /// The external disk that is safe to unplug.
    var ejected: Ejected?

    struct Offered: Equatable {
        var offer: SetupOffer
        var symbol: String
    }

    struct Ejected: Equatable {
        var diskID: String
        var name: String
    }

    @MainActor
    init(_ services: AppServices) {
        sessions = services.agents.sessions
        quotas = services.agents.quotas
        chatTool = services.agents.chatTool
        phase = services.battery.status?.phase
        isCleaning = services.cleanup.isCleaning
        let setups = services.setups.setups
        offers = services.setups.offers.map { offer in
            Offered(offer: offer, symbol: setups.first { $0.id == offer.setupID }?.symbol ?? "square.grid.2x2")
        }
        if let ejection = services.storage.ejection, ejection.state == .ejected {
            ejected = Ejected(diskID: ejection.diskID, name: ejection.diskName)
        }
    }

    init() {}

    /// The lowest quota that is left on any tool, short or weekly window. This is the water in the jar.
    var lowestQuota: Double? { quotas.compactMap(\.lowest).min() }
    var working: [AgentSession] { sessions.filter { $0.state == .working } }
    var waiting: [AgentSession] { sessions.filter { $0.state == .needsYou } }
    /// The tool whose logo and usage stand beside the camera: the one at work, else the one used last, else the one chosen for
    /// talking. Sessions come newest first.
    var usedTool: AgentTool? {
        if let session = sessions.first(where: { $0.state != .done }) ?? sessions.first { return session.tool }
        return (quotas.first { $0.tool == chatTool } ?? quotas.first)?.tool
    }
    /// Nil when that tool gives no answer: the number of another tool would be wrong beside its logo.
    var shownQuota: AgentQuota? { quotas.first { $0.tool == usedTool } }
}

extension AgentQuota {
    var lowest: Double? { [session?.remaining, weekly?.remaining].compactMap { $0 }.min() }
    var shown: QuotaWindow? { session ?? weekly }
    /// How old the figure is, once that is worth saying: since then more may have been used.
    func age(at now: Date) -> TimeInterval? {
        let age = now.timeIntervalSince(readAt)
        return age > 15 * 60 ? age : nil
    }
}

enum Quota {
    static let low = 0.2
    /// Below half a percent every tool shows 0%.
    static let empty = 0.005
}

/// The mood of the mascot. One at a time; the first that applies wins.
enum CompanionMood: CaseIterable, Equatable {
    /// An agent waits for an answer.
    case needsYou
    /// Charging goes on although it was told to stop.
    case cutoffFailed
    /// An agent finished moments ago.
    case finished
    case cleaning
    case working
    case quotaEmpty
    case quotaLow
    case charging
    case relaxed

    static func resolve(_ facts: CompanionFacts, justFinished: Bool = false) -> CompanionMood {
        if !facts.waiting.isEmpty { return .needsYou }
        if facts.phase == .stillCharging { return .cutoffFailed }
        if justFinished { return .finished }
        if facts.isCleaning { return .cleaning }
        if !facts.working.isEmpty { return .working }
        if let quota = facts.lowestQuota {
            if quota < Quota.empty { return .quotaEmpty }
            if quota <= Quota.low { return .quotaLow }
        }
        switch facts.phase {
        case .charging, .pacing, .calibrating: return .charging
        default: return .relaxed
        }
    }

    /// Row of the sprite sheet.
    var sprite: SpriteState {
        switch self {
        case .needsYou, .cutoffFailed: .butuh
        case .finished: .selesai
        case .cleaning: .bersih
        case .working: .kerja
        case .quotaEmpty: .habis
        case .quotaLow: .tipis
        case .charging: .ngecas
        case .relaxed: .santai
        }
    }

    var words: String {
        switch self {
        case .needsYou: t("butuh kamu")
        case .cutoffFailed: t("baterai masih ngecas")
        case .finished: t("agent selesai")
        case .cleaning: t("lagi bersih-bersih")
        case .working: t("nungguin agent kerja")
        case .quotaEmpty: t("kuota habis")
        case .quotaLow: t("kuota tipis")
        case .charging: t("lagi ngecas")
        case .relaxed: t("lagi santai")
        }
    }
}
