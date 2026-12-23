import AppKit
import Observation

struct Clip: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case text(String), link(URL), files([URL])
        /// The bytes as they were copied, and the pasteboard type they had.
        case picture(Data, type: String)
    }
    let id: UUID
    var content: Content
    var date: Date

    init(id: UUID = UUID(), _ content: Content, date: Date) { (self.id, self.content, self.date) = (id, content, date) }

    var bytes: Int {
        switch content {
        case .text(let text): text.utf8.count
        case .picture(let data, _): data.count
        case .link, .files: 0
        }
    }
}

@MainActor
protocol ClipboardSource {
    var changeCount: Int { get }
    /// The user has told macOS that Awet may not read what other apps copy.
    var isDenied: Bool { get }
    /// The app in front, which is almost always the one that copied.
    var frontApp: String? { get }
    /// nil for what must not be kept: passwords, things that are there for a moment, and what a program put there.
    func read() -> Clip.Content?
    func write(_ content: Clip.Content)
}

/// Recent copies, in memory only. Looks at a counter once a second; the contents are read only after it changed.
@MainActor
@Observable
final class ClipboardModel: PageFeed {
    static let most = 12
    static let largest = 8 << 20
    static let room = 24 << 20

    private(set) var clips: [Clip] = []
    private(set) var isDenied = false
    /// The one that was just put back, for a moment.
    private(set) var copied: Clip.ID?
    @ObservationIgnored private let source: any ClipboardSource
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var thanks: Task<Void, Never>?
    @ObservationIgnored private var seen: Int?
    @ObservationIgnored private var frontBefore: String?
    @ObservationIgnored var now: () -> Date = Date.init

    init(source: any ClipboardSource = MacClipboard(), pause: Duration = .seconds(1), fixed: [Clip] = [], isDenied: Bool = false) {
        (self.source, self.pause) = (source, pause)
        (clips, self.isDenied) = (fixed, isDenied)
    }

    var isListening: Bool { watching != nil }

    func start() {
        guard watching == nil else { return }
        // What was copied before the page was switched on stays the user's own business.
        seen = source.changeCount
        frontBefore = source.frontApp
        isDenied = source.isDenied
        watching = Task { [weak self, pause] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pause, tolerance: pause / 2)
                if !Task.isCancelled { self?.look() }
            }
        }
    }

    func stop() {
        watching?.cancel()
        watching = nil
    }

    func look() {
        let front = source.frontApp, before = frontBefore, count = source.changeCount
        frontBefore = front
        // Asked every time: the user may allow it without copying anything new.
        let denied = source.isDenied
        if denied != isDenied { isDenied = denied }
        guard count != seen else { return }
        seen = count
        // Someone who copies a password often leaves that app within the second.
        guard !isDenied, !PasswordApps.contain(front), !PasswordApps.contain(before), let content = source.read() else { return }
        keep(Clip(content, date: now()))
    }

    private func keep(_ clip: Clip) {
        guard clip.bytes <= Self.largest else { return }
        clips.removeAll { $0.content == clip.content }
        clips.insert(clip, at: 0)
        while clips.count > Self.most || clips.reduce(0, { $0 + $1.bytes }) > Self.room { clips.removeLast() }
    }

    func copy(_ clip: Clip) {
        source.write(clip.content)
        seen = source.changeCount
        copied = clip.id
        thanks?.cancel()
        thanks = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { self?.copied = nil }
        }
    }

    func clear() { clips = [] }
}

enum PasswordApps {
    private static let known = [
        "com.1password.", "com.agilebits.", "com.bitwarden.", "com.apple.passwords", "com.apple.keychainaccess", "com.dashlane.", "com.lastpass.",
        "org.keepassxc.", "com.callpod.", "in.sinew.enpass", "me.proton.pass", "com.nordsec.nordpass", "com.markmcguill.strongbox", "com.roboform.",
    ]
    static func contain(_ app: String?) -> Bool {
        guard let app = app?.lowercased() else { return false }
        return known.contains(where: app.hasPrefix)
    }
}

struct MacClipboard: ClipboardSource {
    nonisolated init() {}
    private var board: NSPasteboard { .general }
    var changeCount: Int { board.changeCount }
    var frontApp: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var isDenied: Bool {
        if #available(macOS 15.4, *) { board.accessBehavior == .alwaysDeny } else { false }
    }

    func read() -> Clip.Content? { Self.read(board) }
    func write(_ content: Clip.Content) { Self.write(content, to: board) }

    /// Marks that apps put beside a password or a value that is there for a moment only (nspasteboard.org), and older ones.
    private static let secret: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
        "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType", "Pasteboard generator type", "net.antelle.keeweb",
    ]

    static func read(_ board: NSPasteboard) -> Clip.Content? {
        let types = Set((board.pasteboardItems ?? []).flatMap(\.types).map(\.rawValue) + (board.types ?? []).map(\.rawValue))
        guard !types.isEmpty, types.isDisjoint(with: secret) else { return nil }
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return .files(files)
        }
        if let text = board.string(forType: .string), !text.isEmpty { return content(of: text) }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = board.data(forType: type) { return .picture(data, type: type.rawValue) }
        }
        return nil
    }

    /// Only the words, unless they are marked as secret.
    static func words(_ board: NSPasteboard) -> String? {
        guard Set((board.types ?? []).map(\.rawValue)).isDisjoint(with: secret) else { return nil }
        return board.string(forType: .string).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func content(of text: String) -> Clip.Content? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil {
            return .link(url)
        }
        return .text(text)
    }

    static func write(_ content: Clip.Content, to board: NSPasteboard) {
        board.clearContents()
        switch content {
        case .text(let text): board.setString(text, forType: .string)
        case .link(let url):
            board.setString(url.absoluteString, forType: .string)
            board.setString(url.absoluteString, forType: .URL)
        case .files(let urls): board.writeObjects(urls.map { $0 as NSURL })
        case .picture(let data, let type): board.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
    }
}
