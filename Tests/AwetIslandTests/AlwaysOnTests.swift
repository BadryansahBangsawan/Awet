import AwetCore
import CoreGraphics
import Foundation
import Testing
@testable import AwetIsland

private func track(_ title: String, playing: Bool = true) -> Track {
    Track(app: .spotify, title: title, artist: "Artis", isPlaying: playing, position: 0, length: 200, readAt: Demo.now)
}

/// Plays what it is told to.
final class FakeMusic: MusicSource, @unchecked Sendable {
    private let lock = NSLock()
    private var held: MusicState
    init(_ state: MusicState) { held = state }
    var state: MusicState {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
    func read(askPermission: Bool) async -> MusicState { state }
    func send(_ command: MusicCommand, to app: MusicApp) async -> Bool { true }
}

struct FakeAccessories: AccessorySource {
    var found: [Accessory]? = []
    func read() async -> [Accessory]? { found }
}

final class FakeLyrics: LyricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var titles: [String] = []
    var answer: LyricsAnswer = .missing
    var asked: [String] { lock.withLock { titles } }
    func find(title: String, artist: String, length: TimeInterval) async -> LyricsAnswer {
        lock.withLock { titles.append(title) }
        return answer
    }
}

/// Waits until something that runs in the background has arrived.
@MainActor
private func until(_ isTrue: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if isTrue() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return isTrue()
}

@MainActor
struct PresenceTests {
    private func apply(_ island: IslandModel) { island.update(island.facts, mood: .relaxed, news: []) }

    @Test func hiddenUntilThePointerComes() {
        let island = testIsland([.battery])
        island.services.preferences.islandPresence = .hover
        apply(island)
        #expect(island.stage == .hidden)
        #expect(island.isWaiting)
        island.hover(true)
        #expect(island.stage == .hint)
        island.hover(false)
        #expect(island.stage == .hidden)
        island.open()
        island.close()
        #expect(island.stage == .hidden)
        island.services.preferences.islandPresence = .auto
        apply(island)
        #expect(island.stage == .closed)
    }

    @Test func aFullScreenAppStillHidesTheOneThatWaitsForThePointer() {
        let island = testIsland([.battery])
        island.services.preferences.islandPresence = .hover
        island.isCovered = true
        island.hover(true)
        #expect(island.stage == .hidden)
        #expect(!island.isWaiting)
    }

    @Test func aPinHoldsOverSleepAndFullScreenAndEndsWithClosing() {
        let island = testIsland([.battery, .timer])
        island.setPinned(true)
        #expect(island.isPinned && island.stage.isOpen)
        island.show(.page(.timer))
        island.isAway = true
        island.stepAside()
        #expect(!island.stage.isOpen)
        island.isAway = false
        #expect(island.stage == .open(.page(.timer)))
        island.isCovered = true
        #expect(island.stage == .hidden)
        island.isCovered = false
        #expect(island.stage == .open(.page(.timer)))
        island.close()
        #expect(!island.isPinned && island.stage == .closed)
    }

    @Test func aPinnedPageThatIsSwitchedOffMakesRoomForAnother() {
        let island = testIsland([.battery, .timer])
        island.open(.page(.timer))
        island.setPinned(true)
        island.services.preferences.islandPages = [.battery]
        apply(island)
        #expect(island.stage == .open(.page(.battery)))
        #expect(island.isPinned)
    }

    @Test func theShortcutOpensAndCloses() {
        let island = testIsland([.battery])
        island.toggle()
        #expect(island.stage.isOpen)
        island.toggle()
        #expect(island.stage == .closed)
    }

    @Test func choicesSurviveARestart() {
        let defaults = MemoryDefaults()
        let first = Preferences(defaults: defaults)
        #expect(first.islandPresence == .auto && first.islandRest == .agent && first.islandOpensOnHover)
        // Nothing is sent and nothing registered before the user asks.
        #expect(!first.lyrics && !first.islandShortcut && !first.islandOnAllScreens)
        first.islandPresence = .always
        first.islandRest = .live
        first.islandOpensOnHover = false
        first.lyrics = true
        let second = Preferences(defaults: defaults)
        #expect(second.islandPresence == .always && second.islandRest == .live && !second.islandOpensOnHover && second.lyrics)
    }
}

@MainActor
struct ActivityTests {
    @Test func theClosedIslandShowsWhatGoesOn() async {
        let source = FakeMusic(.playing(track("Satu")))
        var models = PageModels.fakes()
        models.music = MusicModel(source: source)
        let island = testIsland([.music, .timer, .controls], models: models)
        island.isRunning = true
        #expect(island.activity == nil)
        #expect(!models.music.isListening)
        island.services.preferences.islandRest = .live
        island.update(island.facts, mood: .relaxed, news: [])
        #expect(models.music.isListening)
        #expect(await until { island.activity == .song(track("Satu")) })
        island.timer.start()
        #expect(island.activity == .timer)
        island.timer.reset()
        source.state = .playing(track("Satu", playing: false))
        models.music.refresh()
        #expect(await until { island.activity == nil })
        models.control.keepAwake(.open)
        #expect(island.activity == .awake)
        // Closing the page does not end what the closed island needs.
        island.open(.page(.music))
        island.close()
        #expect(models.music.isListening)
        island.isAway = true
        #expect(!models.music.isListening)
    }

    @Test func aNewSongIsToldOnceAndNeverKept() async {
        let source = FakeMusic(.playing(track("Satu")))
        var models = PageModels.fakes()
        models.music = MusicModel(source: source)
        let island = testIsland([.music, .notifications], models: models)
        island.wait = { _ in try await Task.sleep(for: .seconds(600)) }
        island.services.preferences.islandTellsSongs = true
        island.isRunning = true
        #expect(await until { models.music.playing != nil })
        // It played already.
        #expect(island.stage == .closed)
        source.state = .playing(track("Dua"))
        models.music.refresh()
        #expect(await until { island.stage == .news(.song(track("Dua"))) })
        #expect(island.log.entries.isEmpty)
        // Something that matters takes its place, and the song does not come back.
        island.announce([.timerDone(minutes: 5)])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        island.dismissNews()
        #expect(island.stage == .closed)
    }

    @Test func aSongNeverCoversNewsOrAnOpenPage() {
        let island = testIsland([.battery])
        island.announce([.timerDone(minutes: 5)])
        island.glance(.song(track("Satu")))
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        island.open(.page(.battery))
        island.glance(.volume(0.4))
        #expect(island.stage == .open(.page(.battery)))
        island.close()
        island.dismissNews()
        island.isCovered = true
        island.glance(.volume(0.4))
        #expect(island.stage == .hidden)
    }

    @Test func onlyAChangeOfVolumeIsTold() async {
        let source = FakeSound()
        let sound = SoundModel(source: source)
        var told: [Double] = []
        sound.onVolume = { told.append($0) }
        sound.start()
        #expect(await until { sound.state != nil })
        #expect(told.isEmpty)
        source.state.volume = 0.75
        source.changed?()
        #expect(await until { told == [0.75] })
        // Another device has its own volume.
        source.state.current = 2
        source.state.volume = 0.2
        source.changed?()
        #expect(await until { sound.state?.current == 2 })
        #expect(told == [0.75])
        source.state.isMuted = true
        source.changed?()
        #expect(await until { told == [0.75, 0] })
    }
}

@MainActor
struct LyricsTests {
    @Test func readsTimedLines() throws {
        let lyrics = try #require(Lyrics(lrc: "[ar:Artis]\n[00:12.50] Satu\n[00:20.00][01:02.00]Dua\n[00:30.00]\nbukan baris"))
        #expect(lyrics.lines.map(\.at) == [12.5, 20, 30, 62])
        #expect(lyrics.line(at: 3) == "")
        #expect(lyrics.line(at: 13) == "Satu")
        #expect(lyrics.line(at: 31) == "")
        #expect(lyrics.line(at: 100) == "Dua")
        #expect(Lyrics(lrc: "cuma teks") == nil)
    }

    @Test func theQuestionHoldsTheSongAndNothingElse() throws {
        let address = try #require(LRCLibSource.address(title: "A+B & C", artist: "D", length: 200.4))
        #expect(address.absoluteString == "https://lrclib.net/api/get?track_name=A%2BB%20%26%20C&artist_name=D&duration=200")
    }

    @Test func readsTheAnswer() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:01.00] Satu"))
        #expect(LRCLibSource.read(Data(#"{"syncedLyrics":"[00:01.00] Satu"}"#.utf8), code: 200) == .found(lyrics))
        #expect(LRCLibSource.read(Data(#"{"syncedLyrics":null}"#.utf8), code: 200) == .missing)
        #expect(LRCLibSource.read(Data(), code: 404) == .missing)
        #expect(LRCLibSource.read(Data("<html>".utf8), code: 200) == .failed)
        #expect(LRCLibSource.read(Data(), code: 500) == .failed)
    }

    @Test func asksOncePerSongAndForgetsWhenSwitchedOff() async {
        let source = FakeLyrics()
        let model = LyricsModel(source: source)
        model.follow(track("Satu"))
        #expect(await until { model.state == .missing })
        model.follow(track("Satu", playing: false))
        #expect(source.asked == ["Satu"])
        model.follow(nil)
        #expect(model.state == .off)
        source.answer = .failed
        model.follow(track("Dua"))
        #expect(await until { model.state == .failed })
        model.follow(track("Dua"))
        #expect(await until { source.asked == ["Satu", "Dua", "Dua"] })
    }
}

struct MusicOrderTests {
    @Test func readsShuffleAndRepeat() {
        let s = "\u{1F}"
        func order(_ app: MusicApp, _ end: String) -> [String] {
            guard case .playing(let track) = ScriptMusicSource.parse("playing\(s)a\(s)b\(s)1\(s)2\(end)\n", app: app, at: Demo.now) else { return [] }
            return [track.isShuffled.map { "\($0)" } ?? "?", track.repeats?.rawValue ?? "?"]
        }
        #expect(order(.spotify, "\(s)true\(s)false") == ["true", "off"])
        #expect(order(.spotify, "\(s)false\(s)true") == ["false", "all"])
        #expect(order(.music, "\(s)false\(s)one") == ["false", "one"])
        // A player that does not say.
        #expect(order(.music, s) == ["?", "?"])
    }

    @Test func spotifyHasNoRepeatOne() {
        #expect(SongRepeat.off.next(in: .spotify) == .all && SongRepeat.all.next(in: .spotify) == .off)
        #expect(SongRepeat.all.next(in: .music) == .one && SongRepeat.one.next(in: .music) == .off)
    }
}

@MainActor
struct AccessoryTests {
    @Test func readsTheReportOfMacOS() throws {
        let report = """
            {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
            "device_connected":[
              {"TWS":{"device_address":"AA:BB:CC:00:00:01","device_batteryLevelCase":"90%","device_batteryLevelLeft":"52%","device_batteryLevelRight":"58%","device_minorType":"Headphones"}},
              {"Keyboard":{"device_address":"AA:BB:CC:00:00:02","device_batteryLevelMain":"14%","device_minorType":"Keyboard"}},
              {"Stik game":{"device_address":"AA:BB:CC:00:00:03","device_minorType":"Gamepad"}}],
            "device_not_connected":[{"Mouse lama":{"device_address":"AA:BB:CC:00:00:04"}}]}]}
            """
        let found = try #require(BluetoothReport.parse(Data(report.utf8)))
        #expect(found.map(\.name) == ["Keyboard", "Stik game", "TWS"])
        #expect(found.map(\.kind) == [.keyboard, .other, .headphones])
        #expect(found.map(\.level) == [0.14, nil, 0.52])
        #expect(AccessoriesPage.parts(found[2]) != nil && AccessoriesPage.parts(found[0]) == nil)
        #expect(BluetoothReport.parse(Data(#"{"SPBluetoothDataType":[{}]}"#.utf8)) == [])
        #expect(BluetoothReport.parse(Data("rusak".utf8)) == nil)
    }

    @Test func aReportThatDoesNotComeIsSaid() async {
        let model = AccessoryModel(source: FakeAccessories(found: nil))
        model.start()
        #expect(await until { model.state == .failed })
        #expect(!model.isReading)
    }
}
