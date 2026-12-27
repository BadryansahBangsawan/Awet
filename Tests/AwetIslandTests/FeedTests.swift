import AwetCore
import Foundation
import Testing
@testable import AwetIsland

private let notch = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 0, left: nil, right: nil, menuBar: 24)

/// An island with a choice of pages and nothing real behind them.
@MainActor
func testIsland(_ pages: Set<IslandPage>, models: PageModels? = nil, live: Bool = true) -> IslandModel {
    var services = Demo.services()
    services.preferences = Preferences(defaults: MemoryDefaults())
    services.preferences.islandPages = pages
    return IslandModel(services: services, notch: notch, models: models ?? .fakes(), isLive: live)
}

extension PageModels {
    static func fakes() -> PageModels { PageModels(music: MusicModel(source: SilentMusic()), agenda: AgendaModel(source: FakeAgenda()),
            downloads: DownloadsModel(source: FakeDownloads(), pause: .milliseconds(5)), sound: SoundModel(source: FakeSound()),
            control: ControlModel(source: FakeControls()), clipboard: ClipboardModel(source: FakeClipboard(), pause: .milliseconds(5)),
            note: NoteModel(file: SavedFile(nil)), camera: CameraModel(source: FakeCamera()),
            capture: CaptureModel(source: FakeCapture()), shelf: ShelfModel(saved: SavedFile(nil)),
            tools: ToolsModel(source: FakeTools()), watch: WatchModel(source: FakeWatch(), saved: SavedFile(nil)),
            accessories: AccessoryModel(source: FakeAccessories()), lyrics: LyricsModel(source: FakeLyrics())) }
}

struct SilentMusic: MusicSource {
    func read(askPermission: Bool) async -> MusicState { .noApp }
    func send(_ command: MusicCommand, to app: MusicApp) async -> Bool { false }
}

@MainActor
struct LoadingTests {
    /// Pages that read something while they are open.
    @Test(arguments: IslandPage.allCases.filter { [.music, .monitor, .calendar, .downloads, .sound, .notes, .camera, .capture, .files, .accessories].contains($0) })
    func aPageIsLoadedOnlyWhileItIsOpen(page: IslandPage) throws {
        let island = testIsland([page, .battery])
        let feed = try #require(island.feed(page))
        #expect(!feed.isListening)
        island.open(.page(page))
        #expect(feed.isListening)
        island.show(.page(.battery))
        #expect(!feed.isListening)
        island.show(.page(page))
        island.close()
        #expect(!feed.isListening)
        // Switched off while it is on screen.
        island.open(.page(page))
        island.services.preferences.islandPages = [.battery]
        island.update(island.facts, mood: .relaxed, news: [])
        #expect(!feed.isListening)
        island.show(.page(page))
        #expect(!feed.isListening)
    }

    /// Pages that go on reading while the island is closed.
    @Test(arguments: IslandPage.allCases.filter { [.clipboard, .watch].contains($0) })
    func aBackgroundPageIsLoadedOnlyWhileItIsSwitchedOn(page: IslandPage) throws {
        let island = testIsland([.battery])
        let feed = try #require(island.models.background(page))
        func apply() { island.update(island.facts, mood: .relaxed, news: []) }
        island.isRunning = true
        apply()
        #expect(!feed.isListening)
        island.services.preferences.islandPages.insert(page)
        apply()
        #expect(feed.isListening)
        island.isAway = true
        #expect(!feed.isListening)
        island.isAway = false
        #expect(feed.isListening)
        island.services.preferences.islandPages.remove(page)
        apply()
        #expect(!feed.isListening)
        island.services.preferences.islandPages.insert(page)
        apply()
        island.isRunning = false
        #expect(!feed.isListening)
    }

    @Test func aPageThatIsOffLeavesNothingRunning() {
        let island = testIsland([.timer, .notifications, .controls])
        island.timer.start()
        island.models.control.keepAwake(.open)
        #expect(island.models.control.awake == .open)
        island.announce([.timerDone(minutes: 5)])
        #expect(!island.log.entries.isEmpty)
        island.services.preferences.islandPages = [.battery]
        island.update(island.facts, mood: .relaxed, news: [])
        #expect(!island.timer.isActive)
        #expect(island.models.control.awake == nil)
        #expect(island.log.entries.isEmpty)
        island.announce([.timerDone(minutes: 5)])
        #expect(island.log.entries.isEmpty)
    }
}

@MainActor
struct NewsLogTests {
    private let noon = Demo.now
    private func session(_ id: String) -> AgentSession {
        AgentSession(id: id, tool: .codex, project: "proyek-\(id)", state: .needsYou, since: noon)
    }

    @Test func newestFirstAndOnlyToday() {
        let log = NewsLog()
        log.add([.timerDone(minutes: 5)], at: noon - 86_400)
        log.add([.cutoffFailed], at: noon - 60)
        log.add([.timerDone(minutes: 25)], at: noon)
        #expect(log.today(noon).map(\.news) == [.timerDone(minutes: 25), .cutoffFailed])
        log.clear()
        #expect(log.entries.isEmpty)
    }

    @Test func anAgentThatAsksAgainIsOneLine() {
        let log = NewsLog()
        log.add([.needsYou(session("a"))], at: noon - 60)
        log.add([.needsYou(session("b"))], at: noon - 30)
        log.add([.needsYou(session("a"))], at: noon)
        #expect(log.today(noon).count == 2)
        #expect(log.today(noon).first?.date == noon)
    }

    @Test func newsIsKeptEvenWhileAPageIsOpen() {
        let island = testIsland([.notifications, .battery])
        island.open(.page(.battery))
        island.announce([.cutoffFailed])
        #expect(island.log.entries.count == 1)
        island.openEntry(.cutoffFailed)
        #expect(island.stage == .open(.page(.battery)))
    }
}

@MainActor
struct PageKeysTests {
    @Test func arrowsSelectAndReturnOpens() {
        let keys = PageKeys()
        let unused = keys.move(1)
        #expect(!unused)
        var opened: [Int] = []
        keys.select(count: 2) { opened.append($0) }
        let early = keys.press(isSpace: false)
        #expect(!early)
        _ = keys.move(1)
        _ = keys.move(1)
        _ = keys.move(1)
        #expect(keys.index == 1)
        _ = keys.press(isSpace: false)
        #expect(opened == [1])
        // The last row went away.
        keys.select(count: 1) { _ in }
        #expect(keys.index == 0)
    }

    @Test func aValueGoesUpWithTheUpArrow() {
        let keys = PageKeys()
        var value = 5, isMuted = false
        keys.adjust(step: { value += $0 }, space: { isMuted.toggle() })
        _ = keys.move(-1)
        #expect(value == 6)
        _ = keys.press(isSpace: true)
        #expect(isMuted)
    }
}
