import AppKit
import AwetCore

/// Spotify and Music through AppleScript, the only public way to read and control them.
struct ScriptMusicSource: MusicSource {
    func read(askPermission: Bool) async -> MusicState {
        let running = await MainActor.run {
            MusicApp.allCases.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.rawValue).isEmpty }
        }
        var best: MusicState = .noApp
        for app in running {
            let state = await read(app, ask: askPermission)
            if case .playing(let track) = state, track.isPlaying { return state }
            if best == .noApp { best = state } else if case .playing = state { best = state }
        }
        return best
    }

    private func read(_ app: MusicApp, ask: Bool) async -> MusicState {
        switch await Automation.access(to: app.rawValue, asking: ask) {
        case .granted: break
        case .notAsked: return .needsPermission(app)
        case .notRunning: return .noApp
        case .denied: return .denied(app)
        }
        let divide = app == .spotify ? " / 1000" : ""
        let order = app == .spotify
            ? "(shuffling as text) & s & (repeating as text)" : "(shuffle enabled as text) & s & (song repeat as text)"
        let script = """
            tell application id "\(app.rawValue)"
            if player state is stopped then return "stopped"
            set s to character id 31
            set p to round ((player position) * 1000)
            set d to round ((duration of current track)\(divide) * 1000)
            set o to ""
            try
            set o to \(order)
            end try
            return (player state as text) & s & name of current track & s & artist of current track & s & p & s & d & s & o
            end tell
            """
        guard case .ok(let answer) = await AppScript.run(script) else { return .failed(app) }
        return Self.parse(answer, app: app, at: Date())
    }

    static func parse(_ answer: String, app: MusicApp, at date: Date) -> MusicState {
        let parts = answer.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
        guard parts.count >= 5, let position = milliseconds(parts[3]), let length = milliseconds(parts[4])
        else { return .nothingPlaying(app) }
        return .playing(
            Track(
                app: app, title: parts[1], artist: parts[2], isPlaying: parts[0] == "playing", position: position,
                length: length, readAt: date, isShuffled: parts.count > 6 ? parts[5] == "true" : nil,
                repeats: parts.count > 6 ? repeats(parts[6]) : nil))
    }

    /// Spotify answers yes or no, Music with a word.
    private static func repeats(_ word: String) -> SongRepeat? {
        switch word {
        case "true": .all
        case "false": .off
        default: SongRepeat(rawValue: word)
        }
    }

    /// AppleScript writes large numbers like 2.5E+5, with the decimal mark of the user's region.
    private static func milliseconds(_ text: String) -> TimeInterval? {
        Double(text.replacingOccurrences(of: ",", with: ".")).map { max(0, $0 / 1000) }
    }

    func send(_ command: MusicCommand, to app: MusicApp) async -> Bool {
        let words =
            switch command {
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "previous track"
            case .seek(let seconds): "set player position to \(Int(seconds))"
            case .shuffle(let on): "set \(app == .spotify ? "shuffling" : "shuffle enabled") to \(on)"
            case .repeats(let how): app == .spotify ? "set repeating to \(how != .off)" : "set song repeat to \(how.rawValue)"
            }
        if case .ok = await AppScript.run("tell application id \"\(app.rawValue)\" to \(words)") { return true }
        return false
    }
}
