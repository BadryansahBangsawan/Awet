import AppKit
import Observation

struct AgendaEvent: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    /// Red, green and blue of its calendar, 0...1.
    var color: [Double] = [0.6, 0.87, 0.89]
    /// The room of an online meeting, when the event names one.
    var link: URL?
}

enum AgendaAccess: Sendable { case notAsked, granted, denied }

protocol AgendaSource: Sendable {
    func access() -> AgendaAccess
    func ask() async -> AgendaAccess
    func events(from: Date, to: Date) async -> [AgendaEvent]
    /// Calls back after every change until the returned token is released.
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject
}

/// The next events of today and tomorrow. Asks for permission only when the user presses the button.
@MainActor
@Observable
final class AgendaModel: PageFeed {
    enum State: Equatable { case loading, needsPermission, denied, ready([AgendaEvent]) }

    private(set) var state: State = .loading
    @ObservationIgnored private let source: any AgendaSource
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    init(source: any AgendaSource = CalendarSource(), fixed: State? = nil) {
        self.source = source
        if let fixed { state = fixed }
    }

    var isListening: Bool { token != nil }

    func start() {
        switch source.access() {
        case .notAsked: state = .needsPermission
        case .denied: state = .denied
        case .granted: listen()
        }
    }

    func stop() {
        reading?.cancel()
        token = nil
    }

    func ask() {
        reading?.cancel()
        reading = Task { [weak self, source] in
            let answer = await source.ask()
            guard !Task.isCancelled, let self else { return }
            if answer == .granted { self.listen() } else { self.state = .denied }
        }
    }

    private func listen() {
        guard token == nil else { return }
        token = source.watch { [weak self] in Task { @MainActor in self?.refresh() } }
        refresh()
    }

    private func refresh() {
        guard isListening else { return }
        reading?.cancel()
        let now = now(), calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
        reading = Task { [weak self, source] in
            let events = await source.events(from: now, to: end)
            guard !Task.isCancelled else { return }
            self?.state = .ready(events.sorted { ($0.start, $0.title) < ($1.start, $1.title) })
        }
    }

    /// What is still ahead, day by day. On each day the timed events come before those that last all day.
    static func ahead(_ events: [AgendaEvent], at now: Date) -> [AgendaEvent] {
        let calendar = Calendar.current
        func day(_ event: AgendaEvent) -> Date { calendar.startOfDay(for: max(event.start, now)) }
        return events.filter { $0.end > now }.sorted {
            (day($0), $0.isAllDay ? 1 : 0, $0.start) < (day($1), $1.isAllDay ? 1 : 0, $1.start)
        }
    }

    /// The water in the calendar falls with what is left of the day.
    static func dayLeft(at now: Date) -> Double { 1 - now.timeIntervalSince(Calendar.current.startOfDay(for: now)) / 86_400 }

    func open(_ event: AgendaEvent) {
        if let url = event.link ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { open(url) }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { open(url) }
    }
}

/// Finds the room of an online meeting. Only secure links of known services count, so a click never opens a stray address.
enum MeetingLink {
    private static let hosts = [
        "zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "meet.jit.si", "whereby.com",
        "facetime.apple.com", "around.co", "discord.gg", "gotomeeting.com", "chime.aws",
    ]

    static func find(url: URL?, texts: [String?]) -> URL? {
        if let url, isRoom(url) { return url }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            let all = NSRange(text.startIndex..., in: text)
            if let url = detector.matches(in: text, range: all).compactMap(\.url).first(where: isRoom) { return url }
        }
        return nil
    }

    private static func isRoom(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(), url.path().count > 1 else { return false }
        return hosts.contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}
