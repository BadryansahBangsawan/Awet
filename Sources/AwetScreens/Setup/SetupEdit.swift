import AppKit
import AwetCore
import Foundation

/// Items that share a tile on the shelf: one app with its files and pages, one terminal in one folder, one folder.
struct SetupGroup: Identifiable, Equatable {
    enum Kind: Equatable {
        case app(AppReference)
        case terminal(folder: String?, terminal: AppReference?)
        case folder(String)
        case file(String)
        /// Pages for the default browser.
        case web
    }
    var kind: Kind
    var items: [SetupItem]
    var id: UUID { items[0].id }

    var title: String {
        switch kind {
        case .app(let app): app.name
        case .terminal: t("Terminal")
        case .folder: t("Folder")
        case .file: t("File")
        case .web: t("Web")
        }
    }

    var detail: String {
        switch kind {
        case .app:
            let pages = items.filter { if case .website = $0.content { true } else { false } }.count
            let files = items.filter { if case .file = $0.content { true } else { false } }.count
            return [pages > 0 ? t("%d web", pages) : "", files > 0 ? t("%d file", files) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        case .terminal: return t("%d perintah", items.count)
        case .folder(let path), .file(let path): return SetupEdit.short(path)
        case .web: return t("%d web", items.count)
        }
    }
}

/// Changes to a setup that need no screen.
enum SetupEdit {
    static func short(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// It opens something or sets something on the Mac.
    static func canOpen(_ setup: WorkSetup) -> Bool { !setup.items.isEmpty || !setup.mode.parts.isEmpty }

    static func groups(_ items: [SetupItem]) -> [SetupGroup] {
        var groups: [SetupGroup] = []
        for item in items {
            let kind = kind(of: item)
            if let i = groups.firstIndex(where: { same($0.kind, kind) }) {
                groups[i].items.append(item)
                // An app item carries the best name of its app.
                if case .app = item.content { groups[i].kind = kind }
            } else {
                groups.append(SetupGroup(kind: kind, items: [item]))
            }
        }
        return groups
    }

    private static func kind(of item: SetupItem) -> SetupGroup.Kind {
        switch item.content {
        case .app(let app): .app(app)
        case .file(let path, let app): app.map(SetupGroup.Kind.app) ?? .file(path)
        case .folder(let path): .folder(path)
        case .website(_, let browser): browser.map(SetupGroup.Kind.app) ?? .web
        case .command(_, let folder, let terminal): .terminal(folder: folder, terminal: terminal)
        }
    }

    private static func same(_ a: SetupGroup.Kind, _ b: SetupGroup.Kind) -> Bool {
        if case .app(let x) = a, case .app(let y) = b { return x.isSameApp(as: y) }
        return a == b
    }

    /// Moves a whole tile to `index` of the resulting row.
    static func move(group id: UUID, to index: Int, in items: [SetupItem]) -> [SetupItem] {
        var groups = groups(items)
        guard let from = groups.firstIndex(where: { $0.id == id }) else { return items }
        let group = groups.remove(at: from)
        groups.insert(group, at: min(max(0, index), groups.count))
        return groups.flatMap(\.items)
    }

    /// What a dropped or picked URL becomes. nil for a kind a setup cannot hold.
    static func item(from url: URL) -> SetupItem? {
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return SetupItem(.website(address: url.absoluteString, browser: nil))
        }
        guard url.isFileURL else { return nil }
        if url.pathExtension.lowercased() == "app" { return app(at: url).map { SetupItem(.app($0)) } }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
        return SetupItem(isFolder.boolValue ? .folder(path: url.path) : .file(path: url.path, app: nil))
    }

    static func app(at url: URL) -> AppReference? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return AppReference(bundleID: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: url.path)
    }

    /// Adds what is new. The same app, file, folder or page is not listed twice.
    static func add(_ new: [SetupItem], to items: [SetupItem]) -> [SetupItem] {
        new.reduce(into: items) { all, item in
            let isThere = all.contains { old in
                if case .app(let a) = old.content, case .app(let b) = item.content { return a.isSameApp(as: b) }
                return old.content == item.content
            }
            if !isThere { all.append(item) }
        }
    }

    /// The commands of one terminal tile after editing: empty lines go, the tile keeps its place in the list. A command that
    /// did not change keeps its id: a yes to one command must not move to its neighbour when a line above it goes.
    static func commands(_ lines: [String], folder: String?, terminal: AppReference?, replacing ids: [UUID], in items: [SetupItem]) -> [SetupItem] {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var free = items.filter { ids.contains($0.id) }
        let kept = lines.map(trimmed).filter { !$0.isEmpty }.map { text in
            let i = free.firstIndex { if case .command(let old, _, _) = $0.content { trimmed(old) == text } else { false } }
            return (text: text, id: i.map { free.remove(at: $0).id })
        }
        let made = kept.map { line in
            SetupItem(
                id: line.id ?? (free.isEmpty ? UUID() : free.removeFirst().id), .command(text: line.text, folder: folder, terminal: terminal))
        }
        let at = items.firstIndex { ids.contains($0.id) } ?? items.count
        var rest = items.filter { !ids.contains($0.id) }
        rest.insert(contentsOf: made, at: min(at, rest.count))
        return rest
    }

    /// The apps to show for a setup, each once.
    static func apps(_ items: [SetupItem]) -> [AppReference] {
        groups(items).compactMap { if case .app(let app) = $0.kind { app } else { nil } }
    }

    /// "Sen–Jum", "Tiap hari", or the chosen days.
    static func days(_ days: Set<Int>) -> String {
        let names = dayNames
        let sorted = days.sorted().filter { (1...7).contains($0) }
        guard let first = sorted.first, let last = sorted.last else { return t("Nggak pernah") }
        if sorted.count == 7 { return t("Tiap hari") }
        if sorted.count > 2, last - first == sorted.count - 1 { return "\(names[first - 1])–\(names[last - 1])" }
        return sorted.map { names[$0 - 1] }.joined(separator: ", ")
    }

    static var dayNames: [String] { [t("Sen"), t("Sel"), t("Rab"), t("Kam"), t("Jum"), t("Sab"), t("Min")] }

    // MARK: windows

    struct Window: Equatable {
        var app: AppReference
        var frame: CGRect
    }

    /// Fits the recorded places into `size` with a margin. Displays stand side by side, each as large as its windows reach.
    static func windows(_ layout: WindowLayout, in size: CGSize, margin: CGFloat = 12) -> [Window] {
        var order = layout.displays.map(\.id)
        for place in layout.places where !order.contains(place.displayID) { order.append(place.displayID) }
        var left: CGFloat = 0
        var flat: [Window] = []
        for id in order {
            let places = layout.places.filter { $0.displayID == id }
            guard !places.isEmpty else { continue }
            flat += places.map { Window(app: $0.app, frame: $0.frame.offsetBy(dx: left, dy: 0)) }
            left += places.map(\.frame.maxX).max() ?? 0
        }
        guard let first = flat.first else { return [] }
        let all = flat.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        guard all.width > 0, all.height > 0 else { return [] }
        let sx = (size.width - margin * 2) / all.width, sy = (size.height - margin * 2) / all.height
        return flat.map {
            let f = $0.frame
            let scaled = CGRect(
                x: margin + (f.minX - all.minX) * sx, y: margin + (f.minY - all.minY) * sy, width: f.width * sx, height: f.height * sy)
            return Window(app: $0.app, frame: scaled.insetBy(dx: 2, dy: 2))
        }
    }

    // MARK: shortcuts

    /// Why this shortcut cannot be used, or nil.
    static func conflict(
        _ shortcut: SetupShortcut, for id: UUID, setups: [WorkSetup], system: [SetupShortcut] = []
    ) -> String? {
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        if flags.isDisjoint(with: [.control, .option]), !(flags.contains(.command) && flags.contains(.shift)) {
            return t("Tambahin ⌃ atau ⌥, biar nggak bentrok sama pintasan app lain.")
        }
        func same(_ other: SetupShortcut) -> Bool { other.keyCode == shortcut.keyCode && other.modifiers == shortcut.modifiers }
        if let other = setups.first(where: { $0.id != id && $0.shortcut.map(same) == true }) {
            return t("%@ udah dipakai buat %@.", shortcut.label, other.name)
        }
        if system.contains(where: same) { return t("%@ udah dipakai macOS.", shortcut.label) }
        return nil
    }
}
