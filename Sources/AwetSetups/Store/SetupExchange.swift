import AwetCore
import Foundation

/// One setup as a file. Setups are plain data: reading one never opens or runs anything.
enum SetupExchange {
    private static let format = "awet-setup", version = 1, largest = 2_000_000

    private struct Head: Decodable {
        var format: String
        var version: Int
    }
    private struct Whole: Codable {
        var format: String
        var version: Int
        var setup: WorkSetup
    }

    static func export(_ setup: WorkSetup, home: String) throws -> Data {
        var copy = setup
        (copy.shortcut, copy.approvedItems) = (nil, nil)
        copy.items = setup.items.map { item in
            var item = item
            item.content = item.content.mapPaths { path in
                path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
            }
            return item
        }
        // Window titles name the user's documents. The order of the windows is enough elsewhere.
        for layout in copy.layouts.indices {
            for place in copy.layouts[layout].places.indices { copy.layouts[layout].places[place].title = nil }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(Whole(format: format, version: version, setup: copy))
    }

    static func read(_ data: Data) throws -> WorkSetup {
        guard data.count <= largest, let head = try? JSONDecoder().decode(Head.self, from: data), head.format == format else {
            throw SetupFileError.notASetup
        }
        guard head.version <= version else { throw SetupFileError.newerVersion }
        guard head.version == version, var setup = try? JSONDecoder().decode(Whole.self, from: data).setup else {
            throw SetupFileError.unreadable
        }
        setup.id = UUID()
        setup.items = setup.items.map { SetupItem($0.content) }
        // A file may propose a moment, but never start or close anything by itself.
        setup.triggers = setup.triggers.map { SetupTrigger(kind: $0.kind, start: .offer, enabled: $0.enabled) }
        setup.automaticMayClose = false
        setup.asksBefore = true
        setup.shortcut = nil
        (setup.origin, setup.approvedItems) = (.file(approved: false), nil)
        return setup
    }
}

extension SetupItem.Content {
    func mapPaths(_ change: (String) -> String) -> SetupItem.Content {
        switch self {
        case .app, .website: self
        case .file(let path, let app): .file(path: change(path), app: app)
        case .folder(let path): .folder(path: change(path))
        case .command(let text, let folder, let terminal): .command(text: text, folder: folder.map(change), terminal: terminal)
        }
    }

    /// Opening this can run code that nobody on this Mac typed: a command, or a file that is a program.
    var runsCode: Bool {
        switch self {
        case .command: return true
        case .app, .website: return false
        case .file(let path, _), .folder(let path):
            let programs: Set<String> = [
                "app", "command", "sh", "zsh", "bash", "csh", "ksh", "fish", "tool", "py", "rb", "pl", "php", "js", "jar", "jnlp", "scpt", "scptd",
                "applescript", "workflow", "shortcut", "action", "pkg", "mpkg", "terminal", "itermcolors", "webloc", "inetloc", "fileloc", "url",
                "prefpane", "mobileconfig", "service", "osax", "dmg", "saver", "xpc", "bundle", "plugin", "kext",
            ]
            let kind = (path as NSString).pathExtension.lowercased()
            // Without an extension it may be a program too.
            if case .folder = self { return !kind.isEmpty && programs.contains(kind) }
            return kind.isEmpty || programs.contains(kind)
        }
    }
}
