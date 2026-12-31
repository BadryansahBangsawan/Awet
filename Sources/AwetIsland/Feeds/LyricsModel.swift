import Foundation
import Observation

/// The words of a song, each with the second it is sung at.
struct Lyrics: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var at: TimeInterval
        var words: String
    }

    var lines: [Line]

    /// Reads the LRC format: "[01:02.50] words". A line can carry several times, and one without words is a pause.
    init?(lrc: String) {
        var lines: [Line] = []
        for row in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(row.trimmingCharacters(in: .whitespaces)), times: [TimeInterval] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                if let time = Self.time(rest[rest.index(after: rest.startIndex)..<end]) { times.append(time) }
                rest = rest[rest.index(after: end)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { Line(at: $0, words: words) }
        }
        guard lines.contains(where: { !$0.words.isEmpty }) else { return nil }
        self.lines = lines.sorted { $0.at < $1.at }
    }

    private static func time(_ text: Substring) -> TimeInterval? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]), minutes >= 0, seconds >= 0 else { return nil }
        return minutes * 60 + seconds
    }

    /// What is sung at this second. Empty before the first line and in a pause.
    func line(at second: TimeInterval) -> String { lines.last { $0.at <= second }?.words ?? "" }
}

enum LyricsAnswer: Equatable, Sendable { case found(Lyrics), missing, failed }

protocol LyricsSource: Sendable {
    func find(title: String, artist: String, length: TimeInterval) async -> LyricsAnswer
}

/// Looks for the words of the song on the music page, one question per song, and only after the user switched it on.
@MainActor
@Observable
final class LyricsModel {
    enum State: Equatable { case off, looking, ready(Lyrics), missing, failed }

    private(set) var state: State = .off
    @ObservationIgnored private let source: any LyricsSource
    @ObservationIgnored private var song: Track?
    @ObservationIgnored private var search: Task<Void, Never>?

    init(source: any LyricsSource = LRCLibSource()) { self.source = source }

    /// Called with the song on screen, or nil when nobody wants words.
    func follow(_ track: Track?) {
        guard let track else {
            search?.cancel()
            (song, state) = (nil, .off)
            return
        }
        // A question that got no answer is asked again when the page comes back.
        if track.isSame(song), state != .failed { return }
        search?.cancel()
        (song, state) = (track, .looking)
        search = Task { [weak self, source] in
            let answer = await source.find(title: track.title, artist: track.artist, length: track.length)
            guard !Task.isCancelled, let self else { return }
            switch answer {
            case .found(let lyrics): self.state = .ready(lyrics)
            case .missing: self.state = .missing
            case .failed: self.state = .failed
            }
        }
    }
}

/// lrclib.net: free, without an account. It gets the title, the artist and the length of the song, nothing about the user.
struct LRCLibSource: LyricsSource {
    static func address(title: String, artist: String, length: TimeInterval) -> URL? {
        var parts = URLComponents(string: "https://lrclib.net/api/get")
        parts?.queryItems = [
            URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(Int(length.rounded()))),
        ]
        // A plus sign means a space in a query, and URLComponents leaves it as it is.
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }

    func find(title: String, artist: String, length: TimeInterval) async -> LyricsAnswer {
        guard !title.isEmpty, let address = Self.address(title: title, artist: artist, length: length) else { return .missing }
        var request = URLRequest(url: address, timeoutInterval: 10)
        request.setValue("Awet", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await Self.session.data(for: request), let code = (response as? HTTPURLResponse)?.statusCode
        else { return .failed }
        return Self.read(data, code: code)
    }

    static func read(_ data: Data, code: Int) -> LyricsAnswer {
        struct Answer: Decodable { var syncedLyrics: String? }
        if code == 404 { return .missing }
        guard code == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return .failed }
        guard let lyrics = answer.syncedLyrics.flatMap({ Lyrics(lrc: $0) }) else { return .missing }
        return .found(lyrics)
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings)
    }()
}
