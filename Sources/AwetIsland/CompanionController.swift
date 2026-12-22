import AppKit
import AwetCore

/// The notch island and the desktop mascot. The app creates one, sets `openMainWindow`, and calls `start()`.
@MainActor
public final class CompanionController {
    /// Called with the raw value of a `Room` ("settings", "battery", "cleanup", "mac"), or "mascot" for the mascot picker.
    public var openMainWindow: (_ room: String) -> Void = { _ in }

    private let services: AppServices
    private let folder: URL
    private let watch = ScreenWatch()
    private let island: IslandModel
    private let chat: ChatModel
    private let talk: TalkWindows
    private var window: IslandWindow?
    private var mascot: MascotDriver?
    private var facts: CompanionFacts?
    private var finishedUntil = Date.distantPast
    private var calmDown: Task<Void, Never>?
    private var sheetID: String?
    private var size = -1
    private var isAgentStarted = false
    private(set) var isStarted = false
    private var expiry: (offer: SetupOffer.ID, task: Task<Void, Never>)?

    public convenience init(services: AppServices) {
        self.init(services: services, mascotFolder: AwetResources.url("mascots"))
    }

    init(services: AppServices, mascotFolder: URL) {
        self.services = services
        folder = mascotFolder
        let notch = NotchGeometry.home.map(NotchGeometry.init)
            ?? NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeTop: 0, left: nil, right: nil, menuBar: 24)
        island = IslandModel(services: services, notch: notch)
        chat = ChatModel(services: services)
        talk = TalkWindows(chat: chat)
        island.openMainWindow = { [weak self] in self?.openMainWindow($0) }
        chat.openMainWindow = { [weak self] in self?.openMainWindow($0) }
        chat.pickFolder = { await FolderPicker.pick() }
        chat.onTrick = { [weak self] in self?.mascot?.perform($0) }
        chat.onDone = { [weak self] in self?.celebrate() }
        watch.onChange = { [weak self] in self?.presenceChanged() }
        watch.onScreens = { [weak self] in self?.screensChanged() }
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        watch.start()
        observe()
        observeChat()
        apply()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        calmDown?.cancel()
        expiry?.task.cancel()
        expiry = nil
        watch.stop()
        closeIsland()
        island.models.control.sleepAgain()
        closeMascot()
        setAgents(false)
    }

    // MARK: following the services

    private func observe() {
        withObservationTracking {
            _ = CompanionFacts(services)
            _ = (services.setups.offers, services.setups.setups)
            let p = services.preferences
            _ = (p.placement, p.islandPages, p.mascotID, p.mascotSize)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isStarted else { return }
                self.observe()
                self.apply()
            }
        }
    }

    private func apply() {
        let preferences = services.preferences
        let placement = preferences.placement
        setAgents(placement != .off && preferences.islandPages.contains(.agent))
        if placement == .both || placement == .island { openIsland() } else {
            closeIsland()
            // Its switch is gone with the island.
            island.models.control.sleepAgain()
        }
        placement == .both || placement == .desktop ? openMascot() : closeMascot()
        if placement == .off {
            sheetID = nil
            island.show(sheet: nil)
        } else { loadSheet(preferences.mascotID) }
        if size != preferences.mascotSize {
            size = preferences.mascotSize
            mascot?.resize()
        }
        let now = read()
        let news = isStarted && placement != .off ? News.detect(from: facts, to: now, now: Date()) : []
        facts = now
        if news.contains(where: { if case .finished = $0 { true } else { false } }) { celebrate(quietly: true) }
        spread(news)
        presenceChanged()
        showOffer()
    }

    private func read() -> CompanionFacts {
        var facts = CompanionFacts(services)
        if !services.preferences.islandPages.contains(.agent) { (facts.sessions, facts.quotas) = ([], []) }
        return facts
    }

    private func spread(_ news: [News]) {
        guard let facts else { return }
        let mood = CompanionMood.resolve(facts, justFinished: Date() < finishedUntil)
        island.update(facts, mood: mood, news: news)
        mascot?.update(mood: mood, quota: facts.lowestQuota)
        chat.review(facts)
        if let first = news.first { tell(first) }
    }

    private func celebrate(quietly: Bool = false) {
        finishedUntil = Date().addingTimeInterval(6)
        if !quietly { spread([]) }
        calmDown?.cancel()
        calmDown = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6.1))
            if !Task.isCancelled { self?.spread([]) }
        }
    }

    private func tell(_ news: News) {
        if services.preferences.sounds { NSSound(named: "Glass")?.play() }
        guard mascot != nil else { return }
        // More urgent than an offer, which comes back afterwards.
        switch news {
        case .needsYou, .cutoffFailed: if chat.bubble?.offerID != nil { chat.hush() }
        default: break
        }
        let open = { [weak self] (title: String, run: @escaping @MainActor () -> Void) in
            [BubbleAction(title: title, isPrimary: true) { self?.chat.hush(); run() }, BubbleAction(title: t("Nanti")) { self?.chat.hush() }]
        }
        switch news {
        case .needsYou(let session):
            chat.remark(t("%@ butuh kamu.", session.project), actions: open(t("Buka")) { [services] in services.agents.open(session) }, about: news)
        case .cutoffFailed:
            chat.remark(t("Baterainya masih ngecas padahal harusnya berhenti."), actions: open(t("Coba lagi")) { [services] in
                Task { await services.battery.retryCutoff() }
            }, about: news)
        case .finished(let session, let worked): chat.remark(t("%@ beres! %@.", session.project, Words.span(worked)))
        case .quotaLow(let tool, let left, let resets):
            let wait = resets?.timeIntervalSinceNow ?? 0
            let more = wait > 0 ? t(" Keisi lagi %@.", Words.span(wait)) : ""
            chat.remark(t("Kuota %@ tinggal %@.", Words.short(tool), Words.percent(left)) + more)
        case .timerDone: chat.remark(t("Waktunya habis!"))
        case .watched: chat.remark(news.title + ".")
        }
    }

    private func setAgents(_ on: Bool) {
        guard on != isAgentStarted else { return }
        isAgentStarted = on
        on ? services.agents.start() : services.agents.stop()
    }

    // MARK: windows

    private func openIsland() {
        guard window == nil else { return }
        let made = IslandWindow(model: island)
        made.onFrame = { [weak self] in self?.placeTalk() }
        window = made
        island.isRunning = true
    }

    private func closeIsland() {
        guard let window else { return }
        island.isRunning = false
        island.close()
        window.hide()
        self.window = nil
    }

    private func openMascot() {
        guard mascot == nil, let screen = NotchGeometry.home else { return }
        let made = MascotDriver(preferences: services.preferences, screen: screen)
        made.onMove = { [weak self] in self?.placeTalk() }
        made.onClick = { [weak self] in self?.clicked() }
        made.onEscape = { [weak self] in self?.chat.escape() }
        made.onHide = { [weak self] in self?.hideMascot() }
        made.onChoose = { [weak self] in self?.openMainWindow("mascot") }
        made.onThrown = { [weak self] in self?.chat.remark(t("Aduh! Pelan-pelan dong.")) }
        mascot = made
        size = services.preferences.mascotSize
        if let sheet = island.sheet { made.show(sheet: sheet) }
        made.start()
    }

    private func closeMascot() {
        guard let mascot else { return }
        chat.stopWork()
        chat.closeField()
        chat.hush()
        talk.close()
        mascot.stop()
        self.mascot = nil
    }

    private func hideMascot() {
        services.preferences.placement = services.preferences.placement == .both ? .island : .off
    }

    /// One sheet is in memory at a time, shared by the island and the desktop.
    private func loadSheet(_ id: String) {
        guard id != sheetID else { return }
        sheetID = id
        let sheet = SpriteSheet(id: id, folder: folder) ?? SpriteSheet(id: "oyen", folder: folder)
        island.show(sheet: sheet)
        mascot?.show(sheet: sheet)
    }

    private func presenceChanged() {
        island.isCovered = watch.isFullScreen
        island.isAway = watch.isAway
        if watch.isAway { island.close() }
        watch.isAway ? window?.hide() : window?.show()
        mascot?.setPaused(watch.isAway || watch.isFullScreen)
        if watch.isAway || watch.isFullScreen { talk.close() } else { placeTalk() }
    }

    private func screensChanged() {
        guard let screen = NotchGeometry.home else { return }
        window?.screenChanged(NotchGeometry(screen))
        mascot?.screensChanged()
        placeTalk()
    }

    // MARK: talking

    private func clicked() {
        if chat.isFieldOpen {
            chat.closeField()
            mascot?.focus()
        } else {
            chat.openField()
            chat.showSetups(services.setups.setups, active: services.setups.activeID) { [weak self] id in
                self?.chat.hush()
                self?.chat.closeField()
                self?.openSetup(id)
            }
        }
    }

    // MARK: setups

    private func openSetup(_ id: UUID) {
        Task { await SetupLaunch.open(id, services.setups) { [weak self] in self?.openMainWindow($0) } }
    }

    /// The first offer that still holds, said by the mascot when nothing more urgent is on.
    func showOffer() {
        let offer = services.setups.offers.first { $0.expires > chat.now() }
        if let shown = chat.bubble?.offerID, shown != offer?.id { chat.hush() }
        guard let offer else {
            expiry?.task.cancel()
            expiry = nil
            return
        }
        expire(offer)
        let mood = CompanionMood.resolve(read())
        guard mascot != nil, mood != .needsYou, mood != .cutoffFailed, chat.canOffer, chat.bubble?.offerID != offer.id else { return }
        let closes = if case .closeOthers = offer.reason { true } else { false }
        let logos = services.setups.setups.first { $0.id == offer.setupID }.map { BubbleSetup($0).logos } ?? []
        var actions = [
            BubbleAction(title: closes ? t("Tutup") : t("Buka"), isPrimary: true) { [weak self] in self?.take(offer) },
            BubbleAction(title: closes ? t("Biarin") : t("Nanti")) { [weak self] in self?.decline(offer) },
        ]
        if !closes {
            actions.append(BubbleAction(title: t("Yang lain")) { [weak self] in
                self?.decline(offer)
                self?.clicked()
            })
        }
        chat.offer(offer, logos: logos, actions: actions)
        mascot?.perform(.hop)
    }

    private func take(_ offer: SetupOffer) {
        chat.hush()
        Task {
            guard let plan = await services.setups.accept(offer.id) else { return }
            await SetupLaunch.open(plan, services.setups) { [weak self] in self?.openMainWindow($0) }
        }
    }

    private func decline(_ offer: SetupOffer) {
        services.setups.dismiss(offer.id)
        chat.hush()
    }

    /// One sleep until the offer runs out; nothing polls.
    private func expire(_ offer: SetupOffer) {
        guard expiry?.offer != offer.id else { return }
        expiry?.task.cancel()
        let wait = max(0, offer.expires.timeIntervalSince(chat.now()))
        expiry = (offer.id, Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.services.setups.dismiss(offer.id)
            self.showOffer()
        })
    }

    private func observeChat() {
        withObservationTracking {
            _ = (chat.bubble?.text, chat.isThinking, chat.isTalking, chat.isFieldOpen, chat.bubble?.actions.count, chat.bubble?.setups.count)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isStarted else { return }
                self.observeChat()
                self.chat.typesOut = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.mascot?.update(talking: self.chat.isTalking, thinking: self.chat.isThinking, listening: self.chat.isFieldOpen)
                // An offer that had to wait gets its turn.
                if self.chat.bubble == nil { self.showOffer() }
                self.placeTalk()
            }
        }
    }

    private func placeTalk() {
        guard let mascot, isStarted, !watch.isAway, !watch.isFullScreen else { return }
        talk.update(mascot: mascot.figure, area: mascot.area, island: window?.frame)
    }
}

enum FolderPicker {
    @MainActor
    static func pick(button: String = t("Pakai folder ini"), words: String = t("Agent kerja di folder mana?")) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = button
        panel.message = words
        NSApp.activate()
        return await panel.begin() == .OK ? panel.url : nil
    }
}
