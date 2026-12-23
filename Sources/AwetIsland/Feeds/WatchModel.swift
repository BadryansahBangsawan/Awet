import AppKit
import AwetCore
import Observation

struct Watched: Identifiable, Equatable, Codable, Sendable {
    enum Target: Equatable, Hashable, Codable, Sendable { case folder(URL), web(URL), process(String) }
    var id = UUID()
    var target: Target

    var name: String {
        switch target {
        case .folder(let url): url.lastPathComponent
        case .web(let url): (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "") + (url.path() == "/" ? "" : url.path())
        case .process(let name): name
        }
    }
}

enum WatchState: Equatable, Sendable {
    case checking, quiet, running, up
    case changed(Date), down(Date), ended(Date)
    /// The folder is gone, or no such process runs.
    case missing
    case offline

    var isTrouble: Bool {
        switch self {
        case .down, .missing: true
        default: false
        }
    }
}

struct WatchNews: Equatable {
    enum Kind { case changed, down, up, ended }
    var id: UUID
    var kind: Kind
    var name: String
}

enum WebAnswer: Sendable { case up, down, offline }

protocol WatchSource: Sendable {
    /// When something was last added to, taken from or renamed in the folder. nil when it is not there.
    func stamp(_ folder: URL) async -> Date?
    func watch(_ folder: URL, _ changed: @escaping @Sendable () -> Void) -> AnyObject
    func processes(named name: String) async -> [Int32]
    /// Calls back once each time one of them ends.
    func watch(_ processes: [Int32], _ ended: @escaping @Sendable () -> Void) -> AnyObject
    func ask(_ page: URL) async -> WebAnswer
}

/// Watches what the user typed, and only while the page is switched on. Folders and processes send events; a web page is
/// asked once a minute.
@MainActor
@Observable
final class WatchModel: PageFeed {
    static let most = 6

    private(set) var items: [Watched] = []
    private(set) var states: [UUID: WatchState] = [:]
    @ObservationIgnored var onNews: (WatchNews) -> Void = { _ in }
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private let source: any WatchSource
    @ObservationIgnored private let saved: SavedFile
    @ObservationIgnored private let pause: (calm: Duration, doubt: Duration)
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var tokens: [UUID: AnyObject] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var stamps: [UUID: Date] = [:]
    @ObservationIgnored private var told: [UUID: Date] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private let launches: NotificationCenter
    @ObservationIgnored private var launch: NoticeToken?

    init(
        source: any WatchSource = MacWatch(), saved: SavedFile = SavedFile(name: "pantau.json"),
        pause: (calm: Duration, doubt: Duration) = (.seconds(60), .seconds(10)), fixed: [(Watched.Target, WatchState)]? = nil,
        launches: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        (self.source, self.saved, self.pause, self.launches) = (source, saved, pause, launches)
        guard let fixed else { return }
        isLoaded = true
        for (target, state) in fixed {
            let item = Watched(target: target)
            items.append(item)
            states[item.id] = state
        }
    }

    var isListening: Bool { isRunning }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        launch = NoticeToken(launches, NSWorkspace.didLaunchApplicationNotification) { [weak self] in
            Task { @MainActor in self?.look() }
        }
        loading = Task { [weak self, saved] in
            if self?.isLoaded == false {
                let found = (try? await saved.read()).flatMap { try? JSONDecoder().decode([Watched].self, from: $0) } ?? []
                guard let self else { return }
                // Something typed while the file was still being read stays.
                self.items = found + self.items.filter { item in !found.contains { $0.target == item.target } }
                self.isLoaded = true
                if self.items.count > found.count { self.save() }
            }
            guard let self, self.isRunning else { return }
            for item in self.items where self.tasks[item.id] == nil { self.follow(item) }
        }
    }

    func stop() {
        isRunning = false
        launch = nil
        loading?.cancel()
        tasks.values.forEach { $0.cancel() }
        (tasks, tokens) = ([:], [:])
    }

    // MARK: the list

    func add(_ target: Watched.Target) {
        guard items.count < Self.most, !items.contains(where: { $0.target == target }) else { return }
        let item = Watched(target: target)
        items.append(item)
        save()
        if isRunning { follow(item) }
    }

    func remove(_ item: Watched) {
        forget(item)
        items.removeAll { $0.id == item.id }
        (states[item.id], stamps[item.id], told[item.id]) = (nil, nil, nil)
        save()
    }

    /// Looks for the process or the folder once more, or asks the page now.
    func again(_ item: Watched) {
        guard isRunning else { return }
        forget(item)
        states[item.id] = .checking
        follow(item)
    }

    /// Looks again for what was not there. No clock of its own: an app that starts, the page on screen and the wake-up of
    /// a watched web page ask for it.
    func look() {
        guard isRunning else { return }
        for item in items {
            switch (item.target, states[item.id]) {
            case (.process, .missing), (.process, .ended), (.folder, .missing):
                forget(item)
                follow(item)
            default: break
            }
        }
    }

    private func forget(_ item: Watched) {
        tasks[item.id]?.cancel()
        (tasks[item.id], tokens[item.id]) = (nil, nil)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items), isLoaded else { return }
        Task { [saved] in _ = await saved.write(data) }
    }

    // MARK: watching

    private func follow(_ item: Watched) {
        let id = item.id
        if states[id] == nil { states[id] = .checking }
        tasks[id] = switch item.target {
        case .folder(let folder): Task { [weak self] in await self?.followFolder(item, folder) }
        case .process(let name): Task { [weak self] in await self?.followProcess(item, name) }
        case .web(let page): Task { [weak self] in await self?.followPage(item, page) }
        }
    }

    private func followFolder(_ item: Watched, _ folder: URL) async {
        let stamp = await source.stamp(folder)
        guard !Task.isCancelled else { return }
        read(item, stamp)
        // A folder that is not there yet is announced by the nearest one above it that is.
        var place = folder
        var isThere = stamp != nil
        while !isThere, place.path != "/" {
            place.deleteLastPathComponent()
            isThere = await source.stamp(place) != nil
        }
        guard !Task.isCancelled else { return }
        let watched = place
        tokens[item.id] = source.watch(watched) { [weak self] in
            Task { @MainActor in await self?.folderEvent(item, folder, watching: watched) }
        }
    }

    private func folderEvent(_ item: Watched, _ folder: URL, watching place: URL) async {
        guard isRunning, let armed = tokens[item.id] else { return }
        let stamp = await source.stamp(folder)
        // A folder above a missing one can gain the next step of the path, or go itself.
        var hasMoved = false
        if stamp == nil, place.path != folder.path {
            let next = NSString.path(withComponents: Array(folder.pathComponents.prefix(place.pathComponents.count + 1)))
            let isNearer = await source.stamp(URL(fileURLWithPath: next, isDirectory: true)) != nil
            let isGone = await source.stamp(place) == nil
            hasMoved = isNearer || isGone
        }
        // An event that was overtaken by a newer watch says nothing any more.
        guard tokens[item.id] === armed, stamp != stamps[item.id] || hasMoved else { return }
        read(item, stamp)
        // Another folder may stand at this path now, or a nearer one above it.
        forget(item)
        follow(item)
    }

    private func read(_ item: Watched, _ stamp: Date?) {
        defer { stamps[item.id] = stamp }
        guard let stamp else { return states[item.id] = .missing }
        guard let before = stamps[item.id] else {
            if states[item.id] == .checking || states[item.id] == .missing { states[item.id] = .quiet }
            return
        }
        guard stamp != before else { return }
        states[item.id] = .changed(now())
        // A folder that is being filled is one piece of news, not a hundred.
        if let last = told[item.id], now().timeIntervalSince(last) < 60 { return }
        told[item.id] = now()
        tell(item, .changed)
    }

    private func followProcess(_ item: Watched, _ name: String) async {
        let found = await source.processes(named: name)
        guard !Task.isCancelled else { return }
        guard !found.isEmpty else {
            // It was running when nobody was at the Mac.
            if states[item.id] == .running { end(item) } else if case .ended = states[item.id] {} else { states[item.id] = .missing }
            return
        }
        states[item.id] = .running
        tokens[item.id] = source.watch(found) { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning, self.tokens[item.id] != nil else { return }
                self.forget(item)
                // Another one with this name may still run.
                self.follow(item)
            }
        }
    }

    private func end(_ item: Watched) {
        states[item.id] = .ended(now())
        tell(item, .ended)
    }

    private func followPage(_ item: Watched, _ page: URL) async {
        var failures = 0
        while !Task.isCancelled {
            let answer = await source.ask(page)
            guard !Task.isCancelled else { return }
            switch answer {
            case .up:
                failures = 0
                if case .down = states[item.id] { tell(item, .up) }
                states[item.id] = .up
            case .offline: if case .down = states[item.id] {} else { states[item.id] = .offline }
            case .down:
                failures += 1
                // One lost answer is not an outage.
                if failures >= 2 {
                    if case .down = states[item.id] {} else {
                        let wasUp = states[item.id] == .up
                        states[item.id] = .down(now())
                        if wasUp { tell(item, .down) }
                    }
                }
            }
            try? await Task.sleep(for: failures == 1 ? pause.doubt : pause.calm, tolerance: pause.doubt / 2)
            if !Task.isCancelled { look() }
        }
    }

    private func tell(_ item: Watched, _ kind: WatchNews.Kind) { onNews(WatchNews(id: item.id, kind: kind, name: item.name)) }
}

/// What the user typed: a path, a web address, or the name of a process.
enum WatchWords {
    enum Answer: Equatable { case target(Watched.Target), needsHTTPS, nothing }

    static func read(_ text: String) -> Answer {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .nothing }
        if text.hasPrefix("/") || text.hasPrefix("~") {
            return .target(.folder(URL(fileURLWithPath: (text as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL))
        }
        if text.contains("://") { return page(text) }
        guard !text.contains(where: \.isWhitespace) else { return .target(.process(text)) }
        let host = text.prefix { $0 != "/" && $0 != ":" }.lowercased()
        if isThisMac(host), text.count > host.count { return page("http://\(text)") }
        // "nama.app" is a process, "nama.com" an address.
        if host.contains("."), !host.hasSuffix(".app"), !host.hasSuffix("."), text.first != "." { return page("https://\(text)") }
        return .target(.process(text))
    }

    private static func page(_ text: String) -> Answer {
        guard let url = URL(string: text), let host = url.host(), !host.isEmpty, let scheme = url.scheme?.lowercased() else { return .nothing }
        if scheme == "https" || (scheme == "http" && isThisMac(host.lowercased())) { return .target(.web(url)) }
        return scheme == "http" ? .needsHTTPS : .nothing
    }

    private static func isThisMac(_ host: String) -> Bool { ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) }
}
