import Foundation

enum MusicApp: String, CaseIterable, Sendable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Music" }
    /// Posted by the app itself on every change, so nothing has to ask again and again.
    var changeNotice: Notification.Name {
        Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
}

struct Track: Equatable, Sendable {
    var app: MusicApp
    var title: String
    var artist: String
    var isPlaying: Bool
    var position: TimeInterval
    var length: TimeInterval
    var readAt: Date

    func position(at date: Date) -> TimeInterval {
        min(length, position + (isPlaying ? max(0, date.timeIntervalSince(readAt)) : 0))
    }
}

enum MusicState: Equatable, Sendable {
    /// Neither app is open.
    case noApp
    /// macOS will ask when the user presses the button.
    case needsPermission(MusicApp)
    /// The user said no; only System Settings can change that.
    case denied(MusicApp)
    case nothingPlaying(MusicApp)
    case playing(Track)
    case failed(MusicApp)
}

enum MusicCommand: Equatable, Sendable {
    case playPause, next, previous
    case seek(TimeInterval)
}

/// The players on this Mac. Every call may wait for the other app, so none runs on the main actor.
protocol MusicSource: Sendable {
    func read(askPermission: Bool) async -> MusicState
    func send(_ command: MusicCommand, to app: MusicApp) async -> Bool
}
