import AwetCore
import Foundation

/// Finds what an item needs on this Mac right now. The plan and the opening both ask here, so they never disagree.
struct Resolver: Sendable {
    enum Target: Sendable, Equatable {
        case app(URL)
        case document(URL, app: URL?)
        case page(URL, browser: URL?)
        case command(String, folder: String, terminal: URL)
    }
    enum Found: Sendable, Equatable {
        case target(Target, uses: AppReference?)
        case missing(MissingReason)
        case badAddress
    }
    let outside: Outside

    func expand(_ path: String) -> String {
        path == "~" ? outside.home : path.hasPrefix("~/") ? outside.home + path.dropFirst(1) : path
    }

    func find(_ content: SetupItem.Content) async -> Found {
        switch content {
        case .app(let app):
            guard let url = await outside.apps.locate(app) else { return .missing(.appNotInstalled) }
            return .target(.app(url), uses: app)
        case .file(let path, let app):
            if let reason = missing(path) { return .missing(reason) }
            let url = URL(fileURLWithPath: expand(path))
            if let app, let place = await outside.apps.locate(app) { return .target(.document(url, app: place), uses: app) }
            return .target(.document(url, app: nil), uses: await usual(.file(url)))
        case .folder(let path):
            if let reason = missing(path) { return .missing(reason) }
            return .target(.document(URL(fileURLWithPath: expand(path), isDirectory: true), app: nil), uses: nil)
        case .website(let address, let browser):
            guard let url = Self.webAddress(address) else { return .badAddress }
            if let browser, let place = await outside.apps.locate(browser) { return .target(.page(url, browser: place), uses: browser) }
            return .target(.page(url, browser: await outside.apps.defaultApp(for: .web)), uses: await usual(.web))
        case .command(let text, let folder, let terminal):
            let place = folder ?? "~"
            if let reason = missing(place) { return .missing(reason) }
            if let terminal, let app = await outside.apps.locate(terminal) {
                return .target(.command(text, folder: expand(place), terminal: app), uses: terminal)
            }
            guard let app = await outside.apps.defaultApp(for: .terminal) else { return .missing(.appNotInstalled) }
            return .target(.command(text, folder: expand(place), terminal: app), uses: await usual(.terminal))
        }
    }

    /// Opening this can run code: by its kind, or because the "folder" is a program or an app.
    func runsCode(_ content: SetupItem.Content) -> Bool {
        if content.runsCode { return true }
        guard case .folder(let path) = content else { return false }
        return outside.files.exists(expand(path)) && !outside.files.isFolder(expand(path))
    }

    /// A path with nothing behind it yet can still turn out to be a program.
    func isKnownNotToRunCode(_ content: SetupItem.Content) -> Bool {
        if case .folder(let path) = content, !outside.files.exists(expand(path)) { return false }
        return !runsCode(content)
    }

    private func usual(_ kind: DefaultApp) async -> AppReference? {
        guard let url = await outside.apps.defaultApp(for: kind) else { return nil }
        return await outside.apps.describe(url)
    }

    private func missing(_ path: String) -> MissingReason? {
        let path = expand(path)
        guard path.hasPrefix("/"), !path.contains("\0") else { return .fileGone }
        guard !outside.files.exists(path) else { return nil }
        let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
        if parts.count >= 2, parts[0] == "Volumes", !outside.files.diskNames().contains(parts[1]) { return .diskMissing(parts[1]) }
        return .fileGone
    }

    static func webAddress(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let hasScheme = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        // A page from this Mac itself has no certificate.
        let isLocal = text.range(of: "^(localhost|127\\.0\\.0\\.1)([:/]|$)", options: .regularExpression) != nil
        let whole = hasScheme ? text : (isLocal ? "http://" : "https://") + text
        guard let url = URL(string: whole), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false else { return nil }
        return url
    }
    static func isSamePage(_ a: String, _ b: String) -> Bool {
        func plain(_ text: String) -> String { text.hasSuffix("/") ? String(text.dropLast()) : text }
        return plain(a) == plain(b)
    }
}
