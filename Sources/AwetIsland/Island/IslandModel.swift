import AwetCore
import Foundation
import Observation

/// State of the island. Decides what is shown; the panel only follows `stage`.
@MainActor
@Observable
final class IslandModel {
    /// Pages that exist. A page that is not built is absent everywhere instead of being an empty page.
    static let built: [IslandPage] = [.agent, .monitor, .battery, .cleaning, .music, .timer]

    let services: AppServices
    let timer: TimerModel
    let music: MusicModel
    private(set) var stage: IslandStage = .closed
    private(set) var facts: CompanionFacts
    private(set) var mood: CompanionMood = .relaxed
    private(set) var sheet: SpriteSheet?
    var notch: NotchGeometry
    var isCovered = false { didSet { if isCovered != oldValue { settle() } } }
    @ObservationIgnored var openMainWindow: (String) -> Void = { _ in }
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var waiting: [News] = []
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    @ObservationIgnored private var lastTab: IslandTab?
    @ObservationIgnored private var isHovering = false

    init(services: AppServices, notch: NotchGeometry, music: MusicModel, timer: TimerModel) {
        self.services = services
        self.notch = notch
        self.music = music
        self.timer = timer
        facts = CompanionFacts(services)
        timer.onDone = { [weak self] in self?.announce([.timerDone(minutes: $0)]) }
    }

    var pages: [IslandPage] { Self.built.filter(services.preferences.islandPages.contains) }
    var isWide: Bool { !facts.working.isEmpty || !facts.waiting.isEmpty || timer.isRunning }
    var look: IslandLook { .of(stage, notch: notch.notch, isReal: notch.isReal, wide: isWide) }

    func show(sheet: SpriteSheet?) { self.sheet = sheet }

    func update(_ facts: CompanionFacts, mood: CompanionMood, news: [News]) {
        if self.facts != facts { self.facts = facts }
        if self.mood != mood { self.mood = mood }
        waiting.removeAll { !$0.stillHolds(facts) }
        if case .news(let shown) = stage, !shown.stillHolds(facts) { nextNews() }
        announce(news)
        if case .open(.page(let page)) = stage, !pages.contains(page) { show(pages.first.map(IslandTab.page) ?? .all) }
    }

    // MARK: news

    /// News never closes a page the user has open; it is already visible there.
    func announce(_ news: [News]) {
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
        }
        open(pages.contains(page) ? .page(page) : nil)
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
