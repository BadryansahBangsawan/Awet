import AppKit
import AwetCore
import SwiftUI

extension CompanionController {
    /// Named states with fixed data, for comparing with the design. Nothing is shown on screen.
    public static let snapshotNames = [
        "closed", "closed-codex", "agent-old", "closed-unread", "closed-empty", "working", "finished", "needs-you", "quota-low", "cutoff-failed", "tap-closed", "quota", "monitor", "battery", "battery-none", "music", "cleaning", "cleaning-old", "cleaning-locked",
        "timer", "notifications", "notifications-empty", "calendar", "calendar-empty", "calendar-ask",
        "calendar-denied", "downloads", "downloads-idle", "downloads-empty", "downloads-denied",
        "sound", "sound-muted", "sound-screen", "sound-none",
        "controls", "controls-awake", "controls-open", "controls-denied",
        "clipboard", "clipboard-empty", "clipboard-denied",
        "notes", "notes-empty", "notes-unsaved", "notes-unreadable",
        "camera", "camera-ask", "camera-denied", "camera-failed",
        "capture", "capture-empty", "capture-ask", "capture-denied", "capture-failed",
        "files", "files-empty", "files-drop",
        "tools", "tools-color", "tools-plain", "tools-code", "tools-nothing",
        "watch", "watch-calm", "watch-empty", "watch-news", "accessories", "accessories-empty", "all", "all-pages", "mascot-bubble",
        "setups", "setups-many", "setups-empty", "mascot-setups", "mascot-offer",
        "cooler", "cooler-held", "cooler-off", "cooler-away", "cooler-unreached", "cooler-unreadable", "closed-cooler", "news-cooler-dew", "news-cooler-guard",
        "news-offer", "news-offer-close", "news-ssd", "news-ssd-trouble", "news-ejected", "mascot-ssd",
    ]

    static func snapshot(name: String, mascotFolder: URL) -> NSImage {
        let scene = SnapshotScene(name: name, sheet: SpriteSheet(id: "oyen", folder: mascotFolder))
        let renderer = ImageRenderer(content: scene.environment(\.isStill, true).environment(\.colorScheme, .dark))
        renderer.scale = 2
        return renderer.nsImage ?? NSImage(size: SnapshotScene.size)
    }
}

/// The desk of the design previews: 808 x 440, a notch of 179 x 32.
@MainActor
private struct SnapshotScene: View {
    static let size = CGSize(width: 808, height: 440)
    private let model: IslandModel
    private let chat: ChatModel
    private let isTalking: Bool

    init(name: String, sheet: SpriteSheet?) {
        let agents = DemoAgents(), battery = DemoBattery(level: 80, watts: 0, phase: .holding(at: 80))
        isTalking = name.hasPrefix("mascot")
        let setups = DemoSetups(name == "setups-empty" ? .empty : .active)
        if name == "setups-many" { setups.setups += DemoSetups.four.map { var copy = $0; copy.id = UUID(); return copy } }
        switch name {
        case "closed", "finished", "monitor", "battery", "music", "cleaning", "timer", "all", "all-pages":
            agents.sessions = []
            agents.quotas.removeLast()
        case "agent-old": agents.quotas = agents.quotas.map { var old = $0; old.readAt -= 3 * 3600; return old }
        case "closed-codex": agents.sessions = agents.sessions.filter { $0.tool == .codex }
        case "closed-unread": (agents.sessions, agents.quotas) = (Array(agents.sessions.prefix(1)), [])
        case "closed-empty": (agents.sessions, agents.quotas) = ([], [])
        case "working":
            agents.sessions = agents.sessions.map {
                var session = $0
                session.state = .working
                return session
            }
            agents.quotas.removeLast()
        case "cutoff-failed": battery.status?.phase = .stillCharging
        case "tap-closed": battery.status?.phase = .adapterOnly
        case "battery-none": battery.status = nil
        default: break
        }
        let offer = setups.setups.first.map { setup in
            let others = [AppReference(bundleID: "com.hnc.Discord", name: "Discord"), AppReference(bundleID: "com.spotify.client", name: "Spotify")]
            return SetupOffer(
                setupID: setup.id, name: setup.name,
                reason: name == "news-offer-close" ? .closeOthers(others) : .schedule(minute: 540, late: false), expires: Demo.now + 3600)
        }
        if name.hasPrefix("news-offer"), let offer { setups.offers = [offer] }
        let unusual = StorageNotice(
            kind: .unusualWriting, subject: "brave", title: t("%@ lagi banyak nulis", "Brave"),
            body: t("Sekitar %@ dalam 10 menit terakhir.", Fmt.bytes(6_200_000_000)))
        let low = StorageNotice(
            kind: .lowSpace, subject: "internal", title: t("Ruang %@ tinggal dikit", "Macintosh HD"),
            body: t("Sisa %@. SSD lebih awet kalau minimal 10%% kosong.", Fmt.bytes(9_000_000_000)))
        var services = Demo.services(battery: battery, agents: agents, setups: setups)
        let cleanup = DemoCleanup()
        if name == "cleaning-old" { cleanup.lastScan = Demo.now - 3 * 86_400 }
        if name == "cleaning-locked" {
            (cleanup.hasDiskAccess, cleanup.lastScan, cleanup.groups) = (false, nil, [])
        }
        services.cleanup = cleanup
        let cooler = DemoCooler()
        switch name {
        case "cooler-held":
            (cooler.output, cooler.holds, cooler.currentPlace) = (.level(1), [.dew], CoolerPlace(wifi: "Kafe", air: .weather))
            cooler.air = CoolerAir(source: .weather, dewPointC: 24, lowestPlateC: 26)
            cooler.reading = CoolerReading(date: Demo.now, plateC: 28, hotC: 41, rpm: 3200, watts: 8)
        case "cooler-off": (cooler.mode, cooler.link, cooler.reading, cooler.output) = (.off, .idle, nil, .off)
        case "cooler-away": (cooler.link, cooler.reading, cooler.output) = (.notFound, nil, .off)
        case "cooler-unreached": (cooler.link, cooler.reading, cooler.output, cooler.holds) = (.reconnecting, nil, .off, [.outOfReach])
        case "cooler-unreadable": (cooler.chip, cooler.holds, cooler.output) = (nil, [.chipUnreadable], .fanOnly)
        case "closed-cooler":
            // Its own, so the demo's choice stays as it was.
            services.preferences = Preferences(defaults: UserDefaults(suiteName: "awet.demo.cooler") ?? .standard)
            services.preferences.islandRest = .live
        default: break
        }
        services.cooler = cooler
        let desk = CGRect(origin: .zero, size: Self.size)
        let side = (desk.width - 179) / 2
        let notch = NotchGeometry(
            screen: desk, safeTop: 32, left: CGRect(x: 0, y: 408, width: side, height: 32),
            right: CGRect(x: side + 179, y: 408, width: side, height: 32), menuBar: 32)
        model = IslandModel(services: services, notch: notch, models: SnapshotData.models(name), isLive: false,
            only: name == "closed-cooler" ? [.cooler] : name == "all" || Self.isFirst(name) ? IslandPage.initial : Set(IslandPage.allCases))
        model.now = { Demo.now }
        model.show(sheet: sheet)
        chat = ChatModel(services: services)
        chat.typesOut = false
        chat.announce = { _ in }
        let facts = CompanionFacts(services)
        let done = AgentSession(id: "3", tool: .claudeCode, project: "toko-online", state: .done, since: Demo.now)
        model.update(facts, mood: .resolve(facts), news: [])
        switch name {
        case "finished": model.announce([.finished(done, worked: 840)])
        case "needs-you", "mascot-bubble": model.announce(facts.waiting.map(News.needsYou))
        case "quota-low": model.announce([.quotaLow(.codex, remaining: 0.18, resetsAt: Demo.now.addingTimeInterval(2880))])
        case "cutoff-failed": model.announce([.cutoffFailed])
        case "tap-closed": model.announce([.tapClosed(percent: 46)])
        case "quota": model.open(.page(.agent))
        case "watch-news": model.announce([.watched(WatchNews(id: UUID(), kind: .down, name: "toko.example.com"))])
        case "all", "all-pages": model.open(.all)
        case "news-offer", "news-offer-close": model.announce(offer.map { [.offer($0, symbol: setups.setups[0].symbol)] } ?? [])
        case "news-cooler-dew": model.announce([.cooler(CoolerNews(id: "dew", title: t("Udara lembap, dinginnya saya tahan"), icon: .droplets))])
        case "news-cooler-guard":
            model.announce([.cooler(CoolerNews(
                id: "guardFailed", title: t("Pendingin nggak bisa saya atur"), detail: t("Cabut dayanya kalau masih dingin."),
                icon: .triangleAlert, isTrouble: true))])
        case "news-ssd": model.announce([.ssd(unusual)])
        case "news-ssd-trouble": model.announce([.ssd(low)])
        case "news-ejected": model.announce([.ejected(disk: "demo-external", name: "SSD Kerja")])
        default:
            // "calendar-denied" is the calendar page in its denied state.
            let page = name.prefix { $0 != "-" }
            if let page = IslandPage(rawValue: String(page)) { model.open(.page(page)) }
        }
        if name == "mascot-ssd" {
            chat.tell([.ssd(low)])
        } else if name == "mascot-setups" {
            chat.showSetups(setups.setups, active: setups.activeID) { _ in }
        } else if name == "mascot-offer", let setup = setups.setups.first, let offer {
            chat.offer(
                offer, logos: BubbleSetup(setup).logos,
                actions: [BubbleAction(title: t("Buka"), isPrimary: true) {}, BubbleAction(title: t("Nanti")) {}, BubbleAction(title: t("Yang lain")) {}])
        } else if isTalking {
            chat.say(t("Boleh jalanin %@?", "bun test"), actions: [
                BubbleAction(title: t("Boleh"), isPrimary: true) {}, BubbleAction(title: t("Jangan")) {},
            ])
        }
    }

    /// Scenes of the first six pages keep the tab row of the design.
    private static func isFirst(_ name: String) -> Bool { IslandPage.initial.contains { $0.rawValue == name } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: 0xEAD3A9)
            WaterShape(level: 0.45, wave: 26).fill(Color(hex: 0xDFBE87))
            WaterShape(level: 0.25, wave: 18, flipped: true).fill(Color(hex: 0xD1A768))
            if isTalking { talk }
            IslandView(model: model)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var talk: some View {
        ZStack(alignment: .topLeading) {
            SpriteView(sheet: model.sheet, state: .butuh, quota: 0.62, pixel: 2.5).offset(x: 560, y: 209)
            BubbleView(chat: chat, tail: .right).offset(x: 226, y: chat.bubble?.setups.isEmpty == false ? 96 : 206)
            if chat.bubble?.offerID == nil, chat.bubble?.news == nil, chat.bubble?.setups.isEmpty != false { FieldView(chat: chat).offset(x: 194, y: 384) }
        }
    }
}
