import AwetCore
import Foundation
import Observation

/// State of the island. Decides what is shown; the panel only follows `stage`.
@MainActor
@Observable
final class IslandModel {
    /// Pages that exist. A page that is not built is absent everywhere instead of being an empty page.
    static let built: [IslandPage] = [.agent, .monitor, .battery, .cleaning, .music, .notifications, .calendar, .timer, .downloads, .sound, .controls, .clipboard, .notes, .camera, .capture, .files, .tools, .watch, .setups, .accessories, .cooler]

    let services: AppServices
    let models: PageModels
    let keys = PageKeys()
    private let vitals: VitalsFeed
    private let coolerFeed: CoolerFeed
    /// The whole degree of the chip while the cooler cools. Its own, so that the closed island is not drawn again for a
    /// change nobody would see.
    private(set) var coolingDegrees: Int?
    /// Pictures and tests show a page without starting its reader.
    private let isLive: Bool
    /// A fixed choice of pages for pictures, instead of the user's own.
    private let only: Set<IslandPage>?
    private(set) var stage: IslandStage = .closed { didSet { followPage() } }
    /// Called with the next shape while everything still shows the last one: the window needs its room before the movement starts.
    @ObservationIgnored var beforeTurn: (IslandStage, IslandLook) -> Void = { _, _ in }
    private func turn(to next: IslandStage) {
        beforeTurn(next, look(of: next))
        stage = next
    }
    /// Nobody loses the page they write on to a swipe. Elsewhere only a list that scrolls keeps it.
    var keepsVerticalSwipe: Bool { stage == .open(.page(.notes)) }
    @ObservationIgnored private var livePage: IslandPage?
    private(set) var facts: CompanionFacts
    private(set) var mood: CompanionMood = .relaxed
    private(set) var sheet: SpriteSheet?
    var notch: NotchGeometry
    /// The island is part of the desktop now. Without it nothing reads in the background.
    var isRunning = false { didSet { if isRunning != oldValue { followBackground() } } }
    /// Nobody is at the Mac: screen asleep or session locked.
    var isAway = false {
        didSet {
            guard isAway != oldValue else { return }
            followBackground()
            isAway ? hold() : resume()
        }
    }
    var isCovered = false { didSet { if isCovered != oldValue { coverChanged() } } }
    @ObservationIgnored var answerOffer: (SetupOffer, Bool) -> Void = { _, _ in }
    /// Sleeps before news leaves. Tests bring their own clock.
    @ObservationIgnored var wait: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    @ObservationIgnored var openMainWindow: (String) -> Void = { _ in }
    /// Opens the chat of the mascot. False without a mascot on the screen.
    @ObservationIgnored var openChat: () -> Bool = { false }
    /// Where news of the island's own pages goes. The controller sends it the way of all news, with its sound.
    @ObservationIgnored var deliver: ([News]) -> Void = { _ in }
    /// Until the shape of the island has settled.
    @ObservationIgnored var aside = Duration.milliseconds(600)
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var queue = NewsQueue()
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    @ObservationIgnored private var lastTab: IslandTab?
    @ObservationIgnored private var isHovering = false
    /// Stays open whatever the pointer does, until the user lets go of it or closes it. It comes back after a locked screen, a
    /// full-screen app or a picture of the screen.
    private(set) var isPinned = false

    init(services: AppServices, notch: NotchGeometry, models: PageModels? = nil, isLive: Bool = true, only: Set<IslandPage>? = nil) {
        self.services = services
        self.notch = notch
        self.models = models ?? PageModels()
        self.only = only
        self.isLive = isLive
        vitals = VitalsFeed(system: services.system)
        coolerFeed = CoolerFeed(cooler: services.cooler)
        facts = CompanionFacts(services)
        deliver = { [weak self] in self?.announce($0) }
        self.models.watch.onNews = { [weak self] in self?.deliver([.watched($0)]) }
        timer.onDone = { [weak self] in self?.deliver([.timerDone(minutes: $0)]) }
        self.models.music.onSong = { [weak self] in if self?.services.preferences.islandTellsSongs == true { self?.glance(.song($0)) } }
        self.models.sound.onVolume = { [weak self] in if self?.services.preferences.islandTellsVolume == true { self?.glance(.volume($0)) } }
        followCooler()
    }

    private func followCooler() {
        let degrees = withObservationTracking {
            let cooler = services.cooler
            guard cooler.link == .connected, case .level = cooler.output else { return Int?.none }
            return cooler.chip?.hottestC.map { Int($0.rounded()) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.followCooler() }
        }
        if coolingDegrees != degrees { coolingDegrees = degrees }
    }

    var timer: TimerModel { models.timer }
    var music: MusicModel { models.music }
    var log: NewsLog { models.log }

    var pages: [IslandPage] {
        let offered = IslandPage.offered(coolerKnown: services.cooler.isKnown)
        return Self.built.filter { (only ?? services.preferences.islandPages).contains($0) && offered.contains($0) }
    }
    var look: IslandLook { look(of: stage) }
    func look(of stage: IslandStage) -> IslandLook { .of(stage, notch: notch.notch, isReal: notch.isReal, pages: pages) }

    func show(sheet: SpriteSheet?) { self.sheet = sheet }

    func update(_ facts: CompanionFacts, mood: CompanionMood, news: [News]) {
        if self.facts != facts { self.facts = facts }
        if self.mood != mood { self.mood = mood }
        queue.drop { !$0.stillHolds(facts) }
        if case .news(let shown) = stage, !shown.stillHolds(facts) { nextNews() }
        announce(news)
        unload()
        followBackground()
        restAgain()
        if case .open(.page(let page)) = stage, !pages.contains(page) { show(pages.first.map(IslandTab.page) ?? .all) }
    }

    // MARK: readers

    /// Exactly one page is loaded: the one on screen.
    private func followPage() {
        var page: IslandPage?
        if case .open(.page(let shown)) = stage { page = shown }
        guard page != livePage else { return }
        let before = livePage
        livePage = page
        // What is wanted behind the closed island goes on.
        if let before, !isWantedBehind(before) { feed(before)?.stop() }
        keys.reset()
        if isLive { page.flatMap(feed)?.start() }
        // What a page shows and no reader brings.
        switch page {
        case .cleaning:
            services.cleanup.refreshDiskAccess()
            services.cleanup.refreshDisk()
        case .monitor: services.cleanup.refreshDisk()
        case .watch: models.watch.look()
        default: break
        }
    }

    private func followBackground() {
        for page in Self.built {
            guard let feed = models.background(page) else { continue }
            // A page on screen has its reader anyway.
            let wanted = isWantedBehind(page) || isLive && page == livePage && self.feed(page) != nil
            if wanted != feed.isListening { wanted ? feed.start() : feed.stop() }
        }
    }

    /// Whether the reader of a page goes on while the page is not on screen.
    private func isWantedBehind(_ page: IslandPage) -> Bool {
        guard isLive, isRunning, !isAway, pages.contains(page) else { return false }
        let preferences = services.preferences
        return switch page {
        case .clipboard, .watch: true
        case .music: preferences.islandRest == .live || preferences.islandTellsSongs
        case .sound: preferences.islandTellsVolume
        default: false
        }
    }

    /// What stands beside the camera instead of the AI tool. The shortest-lived first.
    var activity: LiveActivity? {
        guard services.preferences.islandRest == .live else { return nil }
        if timer.isActive { return .timer }
        if pages.contains(.music), let song = music.playing { return .song(song) }
        if pages.contains(.cooler), let coolingDegrees { return .cooling(coolingDegrees) }
        return models.control.awake == nil ? nil : .awake
    }

    func feed(_ page: IslandPage) -> (any PageFeed)? {
        switch page {
        case .monitor: vitals
        case .cooler: coolerFeed
        default: models.feed(page)
        }
    }

    /// Ends what a page may leave running in the background once the page is switched off.
    private func unload() {
        if !pages.contains(.timer), timer.isActive { timer.reset() }
        if !pages.contains(.controls), models.control.awake != nil { models.control.sleepAgain() }
        if !pages.contains(.clipboard), !models.clipboard.clips.isEmpty { models.clipboard.clear() }
        if !pages.contains(.notifications), !log.entries.isEmpty { log.clear() }
    }

    // MARK: news

    /// News never closes a page the user has open; it waits, unless that page already shows it.
    func announce(_ news: [News]) {
        if pages.contains(.notifications) {
            // An offer is a question that runs out, not something that happened.
            log.add(news.filter { if case .offer = $0 { false } else { true } }, at: now())
        }
        var fresh = news
        if case .open(.page(let page)) = stage { fresh.removeAll { $0.page == page } }
        if case .news(let shown) = stage { fresh.removeAll { $0 == shown } }
        guard !fresh.isEmpty else { return }
        queue.add(fresh)
        if isAway || stage.isOpen { return }
        if case .news(let shown) = stage {
            guard let first = queue.items.first, first.rank < shown.rank else { return }
            // Interrupted, so it gets another turn.
            if !shown.isGlance { queue.add([shown]) }
        }
        nextNews()
    }

    /// Something small that is only worth a look right now: it never waits, never makes a sound and is not kept in the list.
    func glance(_ news: News) {
        guard !isAway, !isCovered, !stage.isOpen else { return }
        if case .news(let shown) = stage, !shown.isGlance { return }
        dismissal?.cancel()
        turn(to: .news(news))
        dismiss(after: news.stay)
    }

    /// Takes offers off the island, for when the mascot says them instead.
    func withdrawOffers() {
        queue.drop { if case .offer = $0 { true } else { false } }
        if case .news(.offer) = stage { nextNews() }
    }

    private func nextNews() {
        dismissal?.cancel()
        // Something that stays until answered must not sit over a full-screen app.
        let news = isAway ? nil : queue.next(holding: facts) { !isCovered || $0.stay.isFinite }
        guard let news else { return settle() }
        turn(to: .news(news))
        if news.stay.isFinite { dismiss(after: news.stay) }
    }

    private func dismiss(after seconds: TimeInterval) {
        let wait = wait
        dismissal = Task { [weak self] in
            try? await wait(seconds)
            guard !Task.isCancelled, let self else { return }
            if self.isHovering { self.dismiss(after: 2) } else { self.nextNews() }
        }
    }

    func dismissNews() { nextNews() }

    /// Puts the news on screen back in line: nobody can see it.
    private func hold() {
        guard case .news(let shown) = stage else { return }
        if !shown.isGlance { queue.add([shown]) }
        settle()
    }

    private func resume() {
        if case .news = stage { return }
        if isPinned, !stage.isOpen { settle() }
        if !stage.isOpen, !queue.items.isEmpty { nextNews() }
    }

    private func coverChanged() {
        if case .news(let shown) = stage {
            if isCovered, !shown.stay.isFinite { hold() }
            return
        }
        settle()
        resume()
    }

    // MARK: open and close

    func open(_ tab: IslandTab? = nil) {
        dismissal?.cancel()
        let known = lastTab.flatMap { isAvailable($0) ? $0 : nil }
        show(tab ?? known ?? pages.first.map(IslandTab.page) ?? .all)
    }

    /// The camera is the one page a pointer must never switch on by itself, also when it is the first one.
    func openByHover() {
        dismissal?.cancel()
        let known = lastTab.flatMap { $0 != .page(.camera) && isAvailable($0) ? $0 : nil }
        show(known ?? pages.first { $0 != .camera }.map(IslandTab.page) ?? .all)
    }

    func show(_ tab: IslandTab) {
        guard isAvailable(tab) else { return }
        lastTab = tab
        turn(to: .open(tab))
    }

    func close() {
        guard stage.isOpen else { return }
        isPinned = false
        settle()
        resume()
    }

    /// Open from a key anywhere, closed by the same one.
    func toggle() { stage.isOpen ? close() : open() }

    func setPinned(_ on: Bool) {
        if on, !stage.isOpen { open() }
        isPinned = on
    }

    /// Closes without the news that waits: the island must be out of the way, or nobody can see it. A pin holds.
    func stepAside() {
        guard stage.isOpen else { return }
        dismissal?.cancel()
        turn(to: atRest)
    }

    private func settle() {
        dismissal?.cancel()
        // Its page may have been switched off meanwhile.
        if isPinned, !isCovered, !isAway, let tab = lastTab { return turn(to: .open(isAvailable(tab) ? tab : .all)) }
        turn(to: atRest)
    }

    /// The island with nothing open and nothing to tell.
    private var atRest: IslandStage {
        isCovered ? .hidden : isHovering ? .hint : services.preferences.islandPresence == .hover ? .hidden : .closed
    }
    /// It waits for the pointer, also where it cannot be seen.
    var isWaiting: Bool { stage == .closed || stage == .hidden && !isCovered }

    /// The user chose another way of resting.
    private func restAgain() {
        switch stage {
        case .closed, .hidden, .hint: if stage != atRest { turn(to: atRest) }
        case .news, .open: break
        }
    }

    private func isAvailable(_ tab: IslandTab) -> Bool {
        if case .page(let page) = tab { pages.contains(page) } else { true }
    }

    func step(_ step: SwipeReader.Step) {
        switch (step, stage) {
        case (.down, .closed), (.down, .hint), (.down, .hidden): open()
        case (.down, .news(let news)): follow(news)
        case (.up, .open): close()
        case (.up, .news): nextNews()
        case (.next, .open(let tab)): turn(from: tab, by: 1)
        case (.previous, .open(let tab)): turn(from: tab, by: -1)
        default: break
        }
    }

    private func turn(from tab: IslandTab, by distance: Int) {
        let row = pages.map(IslandTab.page) + [.all]
        guard let here = row.firstIndex(of: tab), row.indices.contains(here + distance) else { return }
        show(row[here + distance])
    }

    /// The page that explains a news item.
    func follow(_ news: News) {
        let page: IslandPage
        switch news {
        case .ssd, .ejected: return leave(for: "mac:ssd")
        case .cooler: return leave(for: "tools")
        case .offer(let offer, _): return leave(for: offer.request)
        case .needsYou, .finished, .quotaLow, .cutoffFailed, .tapClosed, .timerDone, .watched, .song, .volume: page = news.page ?? .agent
        }
        open(pages.contains(page) ? .page(page) : nil)
    }

    /// The app the agent runs in, else the mascot's chat, else what the island knows about it.
    func openAgent(_ session: AgentSession) {
        guard services.agents.open(session) || openChat() else { return open(pages.contains(.agent) ? .page(.agent) : nil) }
        if case .news = stage { dismissNews() } else { close() }
    }

    /// From the list of today's news: straight to the agent itself, or to the page that explains it.
    func openEntry(_ news: News) {
        switch news {
        case .needsYou(let session), .finished(let session, _):
            openAgent(session)
        case .quotaLow, .cutoffFailed, .tapClosed, .timerDone, .watched, .ssd, .ejected, .offer, .song, .volume, .cooler: follow(news)
        }
    }

    /// Files that come near open the shelf, whatever the island was showing.
    func files(_ drop: FileDrop) {
        guard pages.contains(.files) else { return }
        switch drop {
        case .near:
            if stage != .open(.page(.files)) { open(.page(.files)) }
            models.shelf.isInviting = true
        case .gone: models.shelf.isInviting = false
        case .dropped(let urls):
            models.shelf.isInviting = false
            models.shelf.add(urls)
        }
    }

    func pickWatchedFolder() {
        stepAside()
        Task {
            defer { resume() }
            guard let folder = await FolderPicker.pick(button: t("Pantau folder ini"), words: t("Folder mana yang mau dipantau?")) else { return }
            models.watch.add(.folder(folder.standardizedFileURL))
            if pages.contains(.watch) { open(.page(.watch)) }
        }
    }

    /// The magnifier of macOS needs the screen; the island comes back with the colour.
    func pickColor() {
        Task {
            let found = await models.tools.pickColor()
            if found, pages.contains(.tools) { open(.page(.tools)) } else { resume() }
        }
        stepAside()
    }

    /// The island steps aside for the picture and comes back with it.
    func take(_ kind: CaptureKind) {
        guard !models.capture.isTaking else { return }
        guard models.capture.mayTake else {
            Task { if await models.capture.checkPermission() { take(kind) } else { models.capture.askPermission() } }
            return
        }
        stepAside()
        Task {
            try? await Task.sleep(for: aside)
            let result = await models.capture.take(kind)
            guard result != .cancelled, pages.contains(.capture) else { return resume() }
            open(.page(.capture))
            if result == .failed { models.capture.fail() }
        }
    }

    func hover(_ inside: Bool) {
        isHovering = inside
        switch stage {
        case .closed where inside: turn(to: .hint)
        case .hidden where inside && !isCovered: turn(to: .hint)
        case .hint where !inside: turn(to: atRest)
        default: break
        }
    }

    func leave(for room: String) {
        close()
        openMainWindow(room)
    }
}
