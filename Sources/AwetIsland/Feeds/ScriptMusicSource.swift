import AppKit
import CoreServices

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
        switch await permission(app, ask: ask) {
        case noErr: break
        case OSStatus(errAEEventWouldRequireUserConsent): return .needsPermission(app)
        case OSStatus(procNotFound): return .noApp
        default: return .denied(app)
        }
        let divide = app == .spotify ? " / 1000" : ""
        let script = """
            tell application id "\(app.rawValue)"
            if player state is stopped then return "stopped"
            set s to character id 31
            set p to round ((player position) * 1000)
            set d to round ((duration of current track)\(divide) * 1000)
            return (player state as text) & s & name of current track & s & artist of current track & s & p & s & d
            end tell
            """
        guard let answer = await run(script) else { return .failed(app) }
        return Self.parse(answer, app: app, at: Date())
    }

    static func parse(_ answer: String, app: MusicApp, at date: Date) -> MusicState {
        let parts = answer.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
        guard parts.count == 5, let position = milliseconds(parts[3]), let length = milliseconds(parts[4])
        else { return .nothingPlaying(app) }
        return .playing(
            Track(
                app: app, title: parts[1], artist: parts[2], isPlaying: parts[0] == "playing", position: position,
                length: length, readAt: date))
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
            }
        return await run("tell application id \"\(app.rawValue)\" to \(words)") != nil
    }

    private func permission(_ app: MusicApp, ask: Bool) async -> OSStatus {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(bundleIdentifier: app.rawValue)
                guard let address = target.aeDesc else { return done.resume(returning: OSStatus(procNotFound)) }
                done.resume(returning: AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, ask))
            }
        }
    }

    /// Runs outside the app's own process so a player that hangs cannot block the island.
    private func run(_ script: String) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: nil) }
                let limit = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: limit)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                limit.cancel()
                done.resume(returning: process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }
}
