import AwetCore
import AwetScreens
import Foundation

enum NoticeKind: String, CaseIterable, Sendable {
    case cutoffFailed, tapClosed, helperLost, helperOutdated, limitReached, chargedToFull, heatPaused, conflict, update, diskFull
    case ssdBudget, ssdWriting, ssdSpace, ssdKeptMounted, ssdRemount, setupOffer, setupClose, setupTrouble, weeklyClean, cooler

    init(_ storage: StorageNotice.Kind) {
        self = switch storage {
        case .budget: .ssdBudget
        case .unusualWriting: .ssdWriting
        case .lowSpace: .ssdSpace
        case .keptMounted: .ssdKeptMounted
        case .remountFailed: .ssdRemount
        }
    }

    /// Where a click on the notification goes.
    var place: (room: Room, page: String?) {
        switch self {
        case .cutoffFailed, .tapClosed, .helperLost, .limitReached, .chargedToFull, .heatPaused, .conflict: (.battery, "now")
        case .helperOutdated: (.settings, "battery")
        case .update: (.settings, "update")
        case .diskFull, .weeklyClean: (.cleanup, "clean")
        case .ssdBudget, .ssdWriting, .ssdSpace, .ssdKeptMounted, .ssdRemount: (.mac, "ssd")
        case .setupOffer, .setupClose, .setupTrouble: (.setup, nil)
        case .cooler: (.tools, "cooler")
        }
    }

    /// What a click asks of the Setup room, as a `CompanionTarget` name. `subject` is the setup's id, or the offer's.
    func target(_ subject: String?) -> String? {
        switch self {
        case .setupOffer: subject.map { "setup:open.\($0)" }
        case .setupClose: subject.map { "setup:close.\($0)" }
        case .setupTrouble: "setup:report"
        default: nil
        }
    }
}

struct Notice: Equatable, Sendable {
    var kind: NoticeKind
    var title: String
    var body: String
    var subject: String?
}

/// What the rules look at, taken from the services at one moment.
struct NotificationFacts: Equatable {
    var now: Date
    var phase: ChargePhase?
    var mode: PowerMode = .normal
    var percent: Int = 0
    /// Below this level the battery would be charging now.
    var resume: Int = 0
    /// The app was updated, its helper was not.
    var isHelperOutdated = false
    var updateVersion: String?
    var freeBytes: Int64?
    /// The user is looking at Awet.
    var isInFront = false
    /// The screen is locked or asleep: what is said now is not seen.
    var isAway = false
    var offers: [SetupOffer] = []
    /// No island and no mascot: offers have only macOS to speak for them.
    var isCompanionOff = false
    var report: SetupReport?
    var weekly: ScheduledClean?
}

/// What was already said, kept across launches.
struct NotificationMemory: Codable, Equatable {
    var helperSeen = false
    var saidCutoff = false
    var saidHelperLost = false
    var saidLimit = false
    var saidFull = false
    var saidConflict: [String] = []
    var heatSeen: Date?
    var updateVersion: String?
    var diskDay: Date?
    /// Optional, so memory saved before them still loads.
    var saidHelperOutdated: Bool?
    var seenOffers: [UUID]?
    var reportDate: Date?
    /// Since when the battery tap is closed.
    var tapClosedSince: Date?
    var saidTapClosed: Bool?
    /// The charger was away since the tap was closed, so a charger now means that the battery should fill.
    var tapIsDue: Bool?
}

/// Turns changes of state into the few things worth interrupting for.
struct NotificationRules {
    private(set) var memory: NotificationMemory
    private var previous: NotificationFacts?
    private var stuckSince: Date?
    private var lostSince: Date?
    private var conflictSince: Date?

    /// How long a state has to stay before it is believed.
    private static let stuckFor: TimeInterval = 60
    private static let lostFor: TimeInterval = 30
    private static let conflictFor: TimeInterval = 60
    /// A heat pause this long after the last one is a new episode.
    private static let heatGap: TimeInterval = 600
    /// Whoever closed the tap knows it at first, and has forgotten it some hours later.
    private static let tapForgottenAfter: TimeInterval = 2 * 3600
    /// Decimal, as Finder counts.
    private static let lowDisk: Int64 = 10_000_000_000

    init(memory: NotificationMemory = NotificationMemory()) {
        self.memory = memory
    }

    mutating func evaluate(_ facts: NotificationFacts) -> [Notice] {
        var notices: [Notice] = []
        battery(facts, into: &notices)
        other(facts, into: &notices)
        setups(facts, into: &notices)
        weekly(facts, into: &notices)
        previous = facts
        return notices
    }

    private mutating func battery(_ facts: NotificationFacts, into notices: inout [Notice]) {
        guard let phase = facts.phase else { return }
        if phase.isControlled {
            memory.helperSeen = true
            memory.saidHelperLost = false
            memory.saidConflict = []
            if phase != .stillCharging { memory.saidCutoff = false }
        }
        if phase == .unplugged { memory.saidLimit = false }
        if facts.percent < 95 { memory.saidFull = false }

        stuckSince = phase == .stillCharging ? stuckSince ?? facts.now : nil
        if let stuckSince, facts.now.timeIntervalSince(stuckSince) >= Self.stuckFor, !memory.saidCutoff {
            memory.saidCutoff = true
            notices.append(Notice(
                kind: .cutoffFailed, title: t("Masih ngecas"),
                body: t("Baterai tetap keisi padahal harusnya berhenti. Cek di Awet atau cabut chargernya.")))
        }

        closedTap(facts, phase, into: &notices)

        lostSince = phase == .helperMissing ? lostSince ?? facts.now : nil
        if lostSince != nil, memory.helperSeen, !memory.saidHelperLost {
            // Looking at Awet while it goes away: the user removed it, or the screen already says so.
            if facts.isInFront {
                memory.saidHelperLost = true
            } else if let lostSince, facts.now.timeIntervalSince(lostSince) >= Self.lostFor {
                memory.saidHelperLost = true
                notices.append(Notice(
                    kind: .helperLost, title: t("Pembantu baterai berhenti"),
                    body: t("Batas ngecas sekarang nggak dijaga. Buka Awet buat pasang lagi.")))
            }
        }

        if !facts.isHelperOutdated {
            memory.saidHelperOutdated = nil
        } else if memory.saidHelperOutdated != true {
            memory.saidHelperOutdated = true
            notices.append(Notice(
                kind: .helperOutdated, title: t("Izin baterai perlu diperbarui"),
                body: t("Awet udah versi baru, pembantu baterainya belum. Klik buat perbarui.")))
        }

        if case .holding = phase, let before = previous, before.phase?.isFilling == true, facts.mode == .normal,
           facts.percent < 100, !memory.saidLimit {
            memory.saidLimit = true
            notices.append(Notice(
                kind: .limitReached, title: t("Udah sampai batas"), body: t("Baterai %@%%, ngecas dihentikan.", "\(facts.percent)")))
        }

        if let before = previous, before.mode == .chargeToFull, facts.percent >= 100,
           facts.mode != .chargeToFull || before.percent < 100, !memory.saidFull {
            memory.saidFull = true
            notices.append(Notice(
                kind: .chargedToFull, title: t("Baterai penuh"), body: t("Udah 100%%. Habis dicabut, balik ke batas biasa.")))
        }

        if case .heatPaused(let celsius) = phase {
            if memory.heatSeen.map({ facts.now.timeIntervalSince($0) > Self.heatGap }) ?? true {
                notices.append(Notice(
                    kind: .heatPaused, title: t("Ngecas istirahat dulu"),
                    body: t("Baterai %@, ngecas lanjut kalau udah adem.", Fmt.celsius(celsius))))
            }
            memory.heatSeen = facts.now
        }

        if case .conflict(let apps) = phase {
            conflictSince = conflictSince ?? facts.now
            if let conflictSince, facts.now.timeIntervalSince(conflictSince) >= Self.conflictFor, memory.helperSeen,
               memory.saidConflict != apps {
                memory.saidConflict = apps
                notices.append(Notice(
                    kind: .conflict, title: t("Bentrok sama %@", apps.first ?? t("app lain")),
                    body: t("Dua aplikasi yang ngatur ngecas bikin batasnya kacau. Tutup salah satu.")))
            }
        } else {
            conflictSince = nil
        }
    }

    /// The battery stays where it is while its tap is closed. That is what the user asked for, until they plug in again
    /// to charge, or forget it.
    private mutating func closedTap(_ facts: NotificationFacts, _ phase: ChargePhase, into notices: inout [Notice]) {
        guard facts.mode == .adapterOnly else {
            (memory.tapClosedSince, memory.saidTapClosed, memory.tapIsDue) = (nil, nil, nil)
            return
        }
        let since = memory.tapClosedSince ?? facts.now
        memory.tapClosedSince = since
        if phase == .unplugged { (memory.saidTapClosed, memory.tapIsDue) = (nil, true) }
        guard phase == .adapterOnly, facts.percent < facts.resume, memory.saidTapClosed != true, !facts.isAway,
              memory.tapIsDue == true || facts.now.timeIntervalSince(since) >= Self.tapForgottenAfter
        else { return }
        (memory.saidTapClosed, memory.tapIsDue) = (true, nil)
        notices.append(Notice(
            kind: .tapClosed, title: t("Keran baterai ketutup"),
            body: t("Baterai %@%% dan nggak diisi walau dicolok. Klik buat buka kerannya.", "\(facts.percent)")))
    }

    private mutating func setups(_ facts: NotificationFacts, into notices: inout [Notice]) {
        let seen = Set(memory.seenOffers ?? [])
        if facts.isCompanionOff {
            for offer in facts.offers where !seen.contains(offer.id) {
                notices.append(Notice(
                    kind: offer.closesOthers ? .setupClose : .setupOffer, title: offer.name, body: offer.text,
                    subject: (offer.closesOthers ? offer.id : offer.setupID).uuidString))
            }
        }
        let pending = facts.offers.map(\.id)
        memory.seenOffers = pending.isEmpty ? nil : pending
        if let report = facts.report, report.automatic, !report.isClean, report.date != memory.reportDate {
            memory.reportDate = report.date
            notices.append(Notice(
                kind: .setupTrouble, title: t("%@ kebuka, ada yang gagal", report.name), body: t("Klik buat lihat yang belum beres.")))
        }
    }

    /// A weekly run that found nothing has nothing to tell.
    private mutating func weekly(_ facts: NotificationFacts, into notices: inout [Notice]) {
        guard let clean = facts.weekly, clean != previous?.weekly else { return }
        let bytes = clean.freedBytes + clean.trashedBytes
        guard bytes > 0 || clean.failures > 0 else { return }
        let body = clean.failures > 0
            ? t("%lld nggak bisa dibersihin. Klik buat coba lagi.", clean.failures)
            : clean.trashedBytes > 0 ? t("Ada di Tong Sampah, kosongin kalau udah yakin.") : t("Ruangnya udah kosong lagi.")
        notices.append(Notice(
            kind: .weeklyClean,
            title: bytes > 0 ? t("Bersih mingguan: %@", Fmt.bytes(bytes)) : t("Bersih mingguan belum beres"), body: body))
    }

    private mutating func other(_ facts: NotificationFacts, into notices: inout [Notice]) {
        if let version = facts.updateVersion, version != memory.updateVersion {
            memory.updateVersion = version
            notices.append(Notice(kind: .update, title: t("Awet %@ udah ada", version), body: t("Klik buat lihat pembaruannya.")))
        }
        if let free = facts.freeBytes, free < Self.lowDisk {
            let day = Calendar.current.startOfDay(for: facts.now)
            if day != memory.diskDay {
                memory.diskDay = day
                notices.append(Notice(
                    kind: .diskFull, title: t("Disk hampir penuh"), body: t("Sisa %@. Buka Bersihkan buat nguras.", Fmt.bytes(free))))
            }
        }
    }
}

extension ChargePhase {
    /// The helper answers and decides.
    fileprivate var isControlled: Bool {
        switch self {
        case .unplugged, .charging, .holding, .pacing, .heatPaused, .adapterOnly, .batteryOnly, .drainingToLimit,
             .stillCharging, .calibrating: true
        case .helperMissing, .conflict, .unreadable, .unsupported: false
        }
    }
    fileprivate var isFilling: Bool {
        switch self {
        case .charging, .pacing: true
        default: false
        }
    }
}
