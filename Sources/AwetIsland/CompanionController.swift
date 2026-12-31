import AppKit
import AwetCore

/// The notch island and the desktop mascot. The app creates one, sets `openMainWindow`, and calls `start()`.
@MainActor
public final class CompanionController {
    /// Called with the raw value of a `Room` ("settings", "battery", "cleanup", "mac"), or "mascot" for the mascot picker.
    public var openMainWindow: (_ room: String) -> Void = { _ in }

    private let services: AppServices
    private let folder: URL
    private let watch: ScreenWatch
    let island: IslandModel
    let chat: ChatModel
    private let talk: TalkWindows
    private(set) var window: IslandWindow?
    private(set) var mascot: MascotDriver?
    /// Copies of the closed island on the other screens.
    private(set) var copies: [CGDirectDisplayID: IslandCopy] = [:]
    /// The screen the island was asked to come to. nil: the one with the camera.
    private var chosenScreen: CGDirectDisplayID?
    private var facts: CompanionFacts?
    private var finishedUntil = Date.distantPast
    private var calmDown: Task<Void, Never>?
    private var sheetID: String?
    private var size = -1
    private var isAgentStarted = false
    private(set) var isStarted = false
    private var expiry: (offer: SetupOffer.ID, task: Task<Void, Never>)?
    /// Offers the island has been given already, so a closed one does not come back.
    private var onIsland: Set<SetupOffer.ID> = []
    /// The sound that goes with news. Tests count it.
    var chime: () -> Void = { NSSound(named: "Glass")?.play() }
    /// Touches each window before it is shown. Tests keep theirs out of sight.
    var dress: (NSPanel) -> Void = { _ in } { didSet { talk.dress = dress } }

    public convenience init(services: AppServices) {
        self.init(services: services, mascotFolder: AwetResources.url("mascots"))
    }

    init(services: AppServices, mascotFolder: URL, models: PageModels? = nil, watch: ScreenWatch? = nil) {
        self.services = services
        let watch = watch ?? ScreenWatch()
        self.watch = watch
        folder = mascotFolder
        let notch = NotchGeometry.home.map(NotchGeometry.init)
            ?? NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeTop: 0, left: nil, right: nil, menuBar: 24)
        island = IslandModel(services: services, notch: notch, models: models)
        chat = ChatModel(services: services)
        talk = TalkWindows(chat: chat)
        island.openMainWindow = { [weak self] in self?.openMainWindow($0) }
        island.openChat = { [weak self] in self?.openChat() ?? false }
        island.deliver = { [weak self] in self?.deliver($0) }
        chat.openMainWindow = { [weak self] in self?.openMainWindow($0) }
        chat.pickFolder = { await FolderPicker.pick() }
        chat.onTrick = { [weak self] in self?.mascot?.perform($0) }
        chat.onDone = { [weak self] in self?.celebrate() }
        watch.onChange = { [weak self] in self?.presenceChanged() }
        watch.onScreens = { [weak self] in self?.screensChanged() }
        chat.isAttended = { [weak self] in self.map { $0.mascot != nil && !$0.watch.isAway && !$0.watch.isFullScreen } ?? false }
        island.answerOffer = { [weak self] offer, yes in
            yes ? self?.take(offer) : self?.decline(offer)
            self?.island.dismissNews()
        }
    }

    /// True while the island or the mascot is where the user can see it, so it says the news and macOS need not.
    private var isAttended: Bool { isStarted && !watch.isAway && (window != nil || mascot != nil && !watch.isFullScreen) }

    /// Says a storage notice. False when nothing is there to say it.
    public func tell(_ notice: StorageNotice) -> Bool {
        guard isAttended else { return false }
        deliver([.ssd(notice)])
        return true
    }

    /// Says news of the cooler. False when nothing is there to say it.
    public func tell(_ news: CoolerNews) -> Bool {
        guard isAttended else { return false }
        deliver([.cooler(news)])
        return true
    }

    /// Says that the battery gets nothing although the Mac is plugged in. False when nothing is there to say it.
    public func tellTapClosed(percent: Int) -> Bool {
        guard isAttended else { return false }
        deliver([.tapClosed(percent: percent)])
        return true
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

    /// A new language needs new windows and nothing else: Melek, a running chat and the timer go on.
    public func reloadLanguage() {
        guard isStarted else { return }
        talk.close()
        island.close()
        window?.hide()
        window = nil
        copies.values.forEach { $0.close() }
        copies = [:]
        mascot?.name()
        apply()
    }

    /// For the global shortcut. Does nothing without an island.
    public func toggleIsland() {
        guard isStarted, window != nil, !watch.isAway else { return }
        island.toggle()
    }

    // MARK: following the services

    private func observe() {
        withObservationTracking {
            _ = CompanionFacts(services)
            _ = (services.setups.offers, services.setups.setups, services.storage.ejection, services.cooler.isKnown)
            let p = services.preferences
            _ = (p.placement, p.islandPages, p.mascotID, p.mascotSize)
            _ = (p.islandPresence, p.islandRest, p.islandOnAllScreens, p.islandTellsSongs, p.islandTellsVolume)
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
        if services.cooler.isKnown { preferences.coolerFound() }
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
        offerOnIsland()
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
        island.update(facts, mood: mood, news: [])
        mascot?.update(mood: mood, quota: facts.lowestQuota)
        chat.review(facts)
        if !news.isEmpty { deliver(news) }
    }

    private func deliver(_ news: [News]) {
        if services.preferences.sounds { chime() }
        island.announce(news)
        if mascot != nil { chat.tell(news) }
    }

    /// Without a mascot the island asks. With one it stays quiet, so the question is asked once.
    private func offerOnIsland() {
        guard window != nil, mascot == nil else {
            onIsland = []
            return island.withdrawOffers()
        }
        let pending = (facts?.offers ?? []).filter { $0.offer.expires > chat.now() }
        let fresh = pending.filter { !onIsland.contains($0.offer.id) }
        onIsland = Set(pending.map(\.offer.id))
        island.announce(fresh.map { .offer($0.offer, symbol: $0.symbol) })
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
        dress(made.panel)
        window = made
        island.isRunning = true
    }

    private func closeIsland() {
        guard let window else { return }
        island.isRunning = false
        island.close()
        window.hide()
        self.window = nil
        chosenScreen = nil
        placeCopies()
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
        dress(made.panel)
        mascot = made
        size = services.preferences.mascotSize
        if let sheet = island.sheet { made.show(sheet: sheet) }
        made.start()
    }

    private func closeMascot() {
        guard let mascot else { return }
        chat.stopWork()
        chat.closeField()
        chat.clearNews()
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
        island.isCovered = watch.isFullScreen && services.preferences.islandPresence != .always
        island.isAway = watch.isAway
        if watch.isAway { island.stepAside() }
        watch.isAway ? window?.hide() : window?.show()
        placeCopies()
        mascot?.setPaused(watch.isAway || watch.isFullScreen)
        chat.sayNext()
        if watch.isAway || watch.isFullScreen { talk.close() } else { placeTalk() }
    }

    private func screensChanged() {
        guard let screen = islandScreen else { return }
        window?.screenChanged(NotchGeometry(screen))
        placeCopies()
        mascot?.screensChanged()
        placeTalk()
    }

    // MARK: other screens

    /// Where the island is. A screen that was unplugged sends it home.
    private var islandScreen: NSScreen? {
        NSScreen.screens.first { $0.displayID != nil && $0.displayID == chosenScreen } ?? NotchGeometry.home
    }

    private func placeCopies() {
        let preferences = services.preferences
        let isWanted = window != nil && preferences.islandOnAllScreens && preferences.islandPresence != .hover && !watch.isAway && !island.isCovered
        if !preferences.islandOnAllScreens, chosenScreen != nil {
            chosenScreen = nil
            if let screen = islandScreen { window?.screenChanged(NotchGeometry(screen)) }
        }
        let here = islandScreen?.displayID
        let others = isWanted ? NSScreen.screens.filter { $0.displayID != nil && $0.displayID != here } : []
        for (id, copy) in copies where !others.contains(where: { $0.displayID == id }) {
            copy.close()
            copies[id] = nil
        }
        for screen in others {
            guard let id = screen.displayID else { continue }
            let place = NotchGeometry(screen)
            if copies[id]?.place == place { continue }
            copies[id]?.close()
            let made = IslandCopy(model: island, place: place) { [weak self] in self?.moveIsland(to: id) }
            dress(made.panel)
            made.show()
            copies[id] = made
        }
    }

    /// A click on a copy brings the island itself there, open.
    private func moveIsland(to id: CGDirectDisplayID) {
        guard let window else { return }
        island.close()
        chosenScreen = id
        guard let screen = islandScreen else { return }
        window.screenChanged(NotchGeometry(screen))
        placeCopies()
        island.open()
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

    private func openChat() -> Bool {
        guard mascot != nil, !watch.isAway, !watch.isFullScreen else { return false }
        chat.openField()
        return true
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
        guard mascot != nil, mood != .needsYou, mood != .cutoffFailed, chat.canOffer, !chat.hasNews, chat.bubble?.offerID != offer.id else { return }
        let closes = offer.closesOthers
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
            _ = (chat.bubble?.text, chat.isThinking, chat.isTalking, chat.isFieldOpen, chat.isWorking, chat.bubble?.actions.count, chat.bubble?.setups.count)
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
