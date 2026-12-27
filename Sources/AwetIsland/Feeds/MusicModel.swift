import AppKit
import AwetCore
import Observation

/// Loaded while the music page is on screen, and behind the closed island when that shows or tells songs: `start` begins
/// listening, `stop` ends it.
@MainActor
@Observable
final class MusicModel: PageFeed {
    private(set) var state: MusicState?
    private(set) var isBusy = false
    /// Another song began while somebody listened.
    @ObservationIgnored var onSong: (Track) -> Void = { _ in }
    @ObservationIgnored private var lastSong: Track?
    @ObservationIgnored private let source: any MusicSource
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(source: any MusicSource = ScriptMusicSource()) { self.source = source }

    /// A page with fixed contents, for pictures.
    init(fixed state: MusicState, source: any MusicSource = ScriptMusicSource()) {
        self.source = source
        self.state = state
    }

    var isListening: Bool { !observers.isEmpty }
    /// The song that plays right now.
    var playing: Track? { if case .playing(let track) = state, track.isPlaying { track } else { nil } }

    func start() {
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        observers = MusicApp.allCases.map { app in
            center.addObserver(forName: app.changeNotice, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    func stop() {
        reading?.cancel()
        lastSong = nil
        guard isListening else { return }
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
    }

    func refresh(askPermission: Bool = false) {
        reading?.cancel()
        reading = Task { [weak self, source] in
            let state = await source.read(askPermission: askPermission)
            guard !Task.isCancelled else { return }
            self?.state = state
            self?.noteSong()
        }
    }

    /// The song that already played when listening began is not news. A pause does not make it new either.
    private func noteSong() {
        guard isListening, let playing else { return }
        defer { lastSong = playing }
        if let lastSong, !playing.isSame(lastSong) { onSong(playing) }
    }

    func send(_ command: MusicCommand) {
        guard case .playing(var track) = state, !isBusy else { return }
        // Show the result at once; the reading that follows corrects it if the player disagreed.
        let now = Date()
        track.position = track.position(at: now)
        track.readAt = now
        switch command {
        case .playPause: track.isPlaying.toggle()
        case .seek(let to): track.position = min(max(0, to), track.length)
        case .shuffle(let on): track.isShuffled = on
        case .repeats(let how): track.repeats = how
        case .next, .previous: break
        }
        state = .playing(track)
        isBusy = true
        Task { [weak self, source, app = track.app] in
            _ = await source.send(command, to: app)
            self?.isBusy = false
            self?.refresh()
        }
    }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}
