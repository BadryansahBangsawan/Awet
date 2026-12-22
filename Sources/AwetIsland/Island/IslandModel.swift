import AwetCore
import Foundation
import Observation

/// State of the island. Decides what is shown; the panel only follows `stage`.
@MainActor
@Observable
final class IslandModel {
    /// Pages that exist. A page that is not built is absent everywhere instead of being an empty page.
    static let built: [IslandPage] = [.agent, .monitor, .battery, .cleaning, .music, .notifications, .calendar, .timer, .downloads, .sound, .controls, .clipboard, .notes, .camera, .capture, .files, .tools, .watch, .setups]

    let services: AppServices
    let models: PageModels
    let keys = PageKeys()
    private let vitals: VitalsFeed
    /// Pictures and tests show a page without starting its reader.
    private let isLive: Bool
    /// A fixed choice of pages for pictures, instead of the user's own.
    private let only: Set<IslandPage>?
    private(set) var stage: IslandStage = .closed { didSet { followPage() } }
    /// A list longer than its page scrolls instead of closing the island.
    @ObservationIgnored var keepsVerticalSwipe = false
    @ObservationIgnored private var livePage: IslandPage?
    private(set) var facts: CompanionFacts
    private(set) var mood: CompanionMood = .relaxed
    private(set) var sheet: SpriteSheet?
    var notch: NotchGeometry
    /// The island is part of the desktop now. Without it nothing reads in the background.
    var isRunning = false { didSet { if isRunning != oldValue { followBackground() } } }
    /// Nobody is at the Mac: screen asleep or session locked.
    var isAway = false { didSet { if isAway != oldValue { followBackground() } } }
    var isCovered = false { didSet { if isCovered != oldValue { settle() } } }
    @ObservationIgnored var openMainWindow: (String) -> Void = { _ in }
    /// Until the shape of the island has settled.
    @ObservationIgnored var aside = Duration.milliseconds(600)
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var waiting: [News] = []
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    @ObservationIgnored private var lastTab: IslandTab?
    @ObservationIgnored private var isHovering = false

    init(services: AppServices, notch: NotchGeometry, models: PageModels? = nil, isLive: Bool = true, only: Set<IslandPage>? = nil) {
        self.services = services
        self.notch = notch
        self.models = models ?? PageModels()
        self.only = only
        self.isLive = isLive
        vitals = VitalsFeed(system: services.system)
        facts = CompanionFacts(services)
        self.models.watch.onNews = { [weak self] in self?.announce([.watched($0)]) }
        timer.onDone = { [weak self] in self?.announce([.timerDone(minutes: $0)]) }
    }

    var timer: TimerModel { models.timer }
    var music: MusicModel { models.music }
    var log: NewsLog { models.log }

    var pages: [IslandPage] { Self.built.filter((only ?? services.preferences.islandPages).contains) }
    var isWide: Bool { !facts.working.isEmpty || !facts.waiting.isEmpty || timer.isRunning }
    var look: IslandLook { .of(stage, notch: notch.notch, isReal: notch.isReal, wide: isWide, pages: pages.count) }

    func show(sheet: SpriteSheet?) { self.sheet = sheet }

    func update(_ facts: CompanionFacts, mood: CompanionMood, news: [News]) {
        if self.facts != facts { self.facts = facts }
        if self.mood != mood { self.mood = mood }
        waiting.removeAll { !$0.stillHolds(facts) }
        if case .news(let shown) = stage, !shown.stillHolds(facts) { nextNews() }
        announce(news)
        unload()
        followBackground()
        if case .open(.page(let page)) = stage, !pages.contains(page) { show(pages.first.map(IslandTab.page) ?? .all) }
    }

    // MARK: readers

    /// Exactly one page is loaded: the one on screen.
    private func followPage() {
        var page: IslandPage?
        if case .open(.page(let shown)) = stage { page = shown }
        guard page != livePage else { return }
        livePage.flatMap(feed)?.stop()
        livePage = page
        keys.reset()
        keepsVerticalSwipe = false
        if isLive { page.flatMap(feed)?.start() }
    }

    private func followBackground() {
        for page in Self.built {
            guard let feed = models.background(page) else { continue }
            let wanted = isLive && isRunning && !isAway && pages.contains(page)
            if wanted != feed.isListening { wanted ? feed.start() : feed.stop() }
        }
    }

    func feed(_ page: IslandPage) -> (any PageFeed)? { page == .monitor ? vitals : models.feed(page) }

    /// Ends what a page may leave running in the background once the page is switched off.
    private func unload() {
        if !pages.contains(.timer), timer.isActive { timer.reset() }
        if !pages.contains(.controls), models.control.awake != nil { models.control.sleepAgain() }
        if !pages.contains(.clipboard), !models.clipboard.clips.isEmpty { models.clipboard.clear() }
        if !pages.contains(.notifications), !log.entries.isEmpty { log.clear() }
    }

    // MARK: news

    /// News never closes a page the user has open; it is already visible there.
    func announce(_ news: [News]) {
        if pages.contains(.notifications) { log.add(news, at: now()) }
        guard !news.isEmpty, !stage.isOpen else { return }
        waiting.append(contentsOf: news.filter { !waiting.contains($0) })
        waiting.sort { $0.rank < $1.rank }
        if case .news(let shown) = stage, shown.rank <= (waiting.first?.rank ?? .max) { return }
        nextNews()
    }

    private func nextNews() {
        dismissal?.cancel()
        guard !waiting.isEmpty else { return settle() }
        let news = waiting.removeFirst()
        stage = .news(news)
        dismiss(after: news.stay)
    }

    private func dismiss(after seconds: TimeInterval) {
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if self.isHovering { self.dismiss(after: 2) } else { self.nextNews() }
        }
    }

    func dismissNews() { nextNews() }

    // MARK: open and close

    func open(_ tab: IslandTab? = nil) {
        dismissal?.cancel()
        waiting.removeAll()
        let known = lastTab.flatMap { isAvailable($0) ? $0 : nil }
        show(tab ?? known ?? pages.first.map(IslandTab.page) ?? .all)
    }

    func show(_ tab: IslandTab) {
        guard isAvailable(tab) else { return }
        lastTab = tab
        stage = .open(tab)
    }

    func close() {
        guard stage.isOpen else { return }
        settle()
    }

    private func settle() {
        dismissal?.cancel()
        stage = isCovered ? .hidden : isHovering ? .hint : .closed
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
        case .needsYou, .finished, .quotaLow: page = .agent
        case .cutoffFailed: page = .battery
        case .timerDone: page = .timer
        case .watched: page = .watch
        }
        open(pages.contains(page) ? .page(page) : nil)
    }

    /// From the list of today's news: straight to the agent itself, or to the page that explains it.
    func openEntry(_ news: News) {
        switch news {
        case .needsYou(let session), .finished(let session, _):
            close()
            services.agents.open(session)
        case .quotaLow, .cutoffFailed, .timerDone, .watched: follow(news)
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
        close()
        Task {
            guard let folder = await FolderPicker.pick(button: t("Pantau folder ini"), words: t("Folder mana yang mau dipantau?")) else { return }
            models.watch.add(.folder(folder.standardizedFileURL))
            if pages.contains(.watch) { open(.page(.watch)) }
        }
    }

    /// The magnifier of macOS needs the screen; the island comes back with the colour.
    func pickColor() {
        Task {
            let found = await models.tools.pickColor()
            if found, pages.contains(.tools) { open(.page(.tools)) }
        }
        close()
    }

    /// The island steps aside for the picture and comes back with it.
    func take(_ kind: CaptureKind) {
        guard models.capture.isReady() else { return }
        close()
        Task {
            try? await Task.sleep(for: aside)
            let result = await models.capture.take(kind)
            guard result != .cancelled, pages.contains(.capture) else { return }
            open(.page(.capture))
            if result == .failed { models.capture.fail() }
        }
    }

    func hover(_ inside: Bool) {
        isHovering = inside
        switch stage {
        case .closed where inside: stage = .hint
        case .hint where !inside: stage = .closed
        default: break
        }
    }

    func leave(for room: String) {
        close()
        openMainWindow(room)
    }
}
