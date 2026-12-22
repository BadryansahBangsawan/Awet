import AppKit
import AwetCore
import Observation

/// Loaded only while the music page is on screen: `start` begins listening, `stop` ends it.
@MainActor
@Observable
final class MusicModel: PageFeed {
    private(set) var state: MusicState?
    private(set) var isBusy = false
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
        }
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
