import Darwin
import Foundation
import AwetCore

/// Last gate before any file leaves its place. Refusals are plain sentences.
enum PathGuard {
    static func appIdentityIssue(_ app: AppInfo) -> String? {
        let id = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !name.isEmpty, !hasControl(id), !hasControl(name) else {
            return t("App ini nggak punya nama atau id yang jelas.")
        }
        let lowerID = id.lowercased()
        if lowerID == "com.apple" || lowerID.hasPrefix("com.apple.") {
            return t("App bawaan Mac nggak bisa dihapus.")
        }
        if lowerID == "com.awet" || lowerID.hasPrefix("com.awet.") || name.lowercased() == "awet" {
            return t("Ini bagian dari Awet.")
        }
        return nil
    }

    static func refusal(for path: String, env: AppEnvironment, app: AppInfo? = nil) -> String? {
        if let app, let issue = appIdentityIssue(app) { return issue }
        guard path.hasPrefix("/"), !hasControl(path) else { return t("Lokasi file-nya nggak jelas.") }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ $0 != "." && $0 != ".." && !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return t("Lokasi file-nya nggak jelas.")
        }
        guard let place = places(env).filter({ path.hasPrefix($0.root + "/") }).max(by: { $0.root.count < $1.root.count }) else {
            return t("Ini di luar folder yang boleh disentuh Awet.")
        }
        let inside = path.dropFirst(place.root.count + 1).split(separator: "/").map(String.init)
        guard !inside.contains(where: belongsToAppleOrAwet) else { return t("Ini milik macOS atau Awet.") }
        guard place.kind.allows(inside) else { return t("Folder ini dipakai bareng app lain.") }
        var parent = place.root
        for part in [""] + inside.dropLast() {
            if !part.isEmpty { parent += "/" + part }
            if isLink(parent) { return t("Folder ini ternyata cuma pintasan ke tempat lain.") }
        }
        return nil
    }

    static func refusal(for url: URL, env: AppEnvironment, app: AppInfo? = nil) -> String? {
        refusal(for: url.path, env: env, app: app)
    }

    static func isLink(_ path: String) -> Bool {
        FileIdentity(path: path)?.isLink ?? false
    }

    /// True for `com.apple.x`, but also `group.com.apple.notes` and `243LU875E5.groups.com.apple.podcasts`. Shortcuts still
    /// uses the name of Workflow, the app it came from: `group.is.workflow.my.app`.
    static func belongsToAppleOrAwet(_ name: String) -> Bool {
        let lower = "." + name.lowercased() + "."
        return lower == ".apple." || lower.contains(".com.apple.") || lower.contains(".com.awet.")
            || lower.contains(".is.workflow.")
            || lower == ".awet.app." || lower == ".awet-helper."
    }

    private enum Kind {
        case library, apps, files

        func allows(_ inside: [String]) -> Bool {
            switch self {
            case .library:
                // One folder down everything is shared: `Caches`, `Preferences`, `Mail`.
                guard inside.count >= 2, SharedNames.itemFolders.contains(inside[0].lowercased()) else { return false }
                let inFolder = inside.dropFirst().joined(separator: "/").lowercased()
                return !SharedNames.nestedFolders.contains(inside[0].lowercased() + "/" + inFolder)
                    && !SharedNames.system.contains(inside[1].lowercased())
            case .apps:
                return inside.last?.lowercased().hasSuffix(".app") == true
                    && !inside.dropLast().contains { $0.lowercased().hasSuffix(".app") }
            case .files:
                return !inside.isEmpty
            }
        }
    }

    private static func places(_ env: AppEnvironment) -> [(root: String, kind: Kind)] {
        [(env.userLibrary, Kind.library), (env.systemLibrary, .library)].map { (clean($0.0), $0.1) }
            + [env.receipts, env.darwinCache, env.darwinTemp].map { (clean($0), .files) }
            + (env.applications + [env.shared]).map { (clean($0), .apps) }
    }

    private static func clean(_ url: URL) -> String {
        var value = url.path
        while value.count > 1 && value.hasSuffix("/") { value.removeLast() }
        return value
    }

    private static func hasControl(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}

/// Names that say nothing about one app, lowercased.
enum SharedNames {
    /// Folders of a Library that hold one item per app.
    static let itemFolders: Set<String> = [
        "application support", "application scripts", "caches", "containers", "group containers", "httpstorages",
        "launchagents", "launchdaemons", "logs", "preferences", "privilegedhelpertools", "saved application state", "webkit",
    ]
    static let nestedFolders: Set<String> = [
        "preferences/byhost", "logs/diagnosticreports", "application support/crashreporter",
    ]
    /// Folders and files of macOS itself that carry no `com.apple` in their name.
    static let system: Set<String> = [
        ".globalpreferences.plist", ".globalpreferences_m.plist", "addressbook", "animoji", "app store", "callhistorydb",
        "callhistorytransactions", "cloudkit", "clouddocs", "contextstoreagent.plist", "default.store", "diskimages",
        "dock", "facetime", "familycircle", "fileprovider", "geoservices", "icloud", "icdd", "knowledge", "locationaccessstored",
        "localstorage", "loginwindow.plist", "metadata", "mobilemeaccounts.plist", "mobilesync", "networkserviceproxy",
        "passkit", "pbs.plist", "photos", "quick look", "siritts", "syncservices", "systemconfiguration", "tipsd",
        "videosubscriptionsd",
    ]
    /// Program and folder names many apps share, so a match proves nothing.
    static let generic: Set<String> = system.union([
        "adobe", "agent", "app", "application", "apps", "autoupdate", "backup", "backups", "bin", "cache", "caches", "client",
        "config", "crashpad", "daemon", "data", "default", "electron", "electron.app", "google", "helper", "homebrew", "java",
        "launcher", "logs", "main", "microsoft", "mozilla", "node", "node-gyp", "npm", "nwjs", "pip", "python", "python3",
        "ruby", "run", "server", "setup", "shared", "sparkle", "start", "temp", "temporaryitems", "tmp", "typescript",
        "updater", "yarn",
    ])
}

/// What a file is, not what it is called: stays the same when it is renamed, differs when it was swapped.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let owner: uid_t
    let group: gid_t
    let mode: mode_t

    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        owner = info.st_uid
        group = info.st_gid
        mode = info.st_mode
    }

    var isLink: Bool { mode & S_IFMT == S_IFLNK }
    var isFolder: Bool { mode & S_IFMT == S_IFDIR }

    /// The same facts as `stat -f %d:%i:%u:%g:%p` prints them.
    var text: String { "\(device):\(inode):\(owner):\(group):\(String(mode, radix: 8))" }
}

/// Where the administrator step may work. Root follows names, and in a folder the user can change another program could
/// swap a parent for a link between the check and the move. So every folder on the way must belong to the system.
enum SystemFolder {
    static func isLocked(_ folder: URL, owners: Set<uid_t>) -> Bool {
        guard let real = realPath(folder.path) else { return false }
        return holds(folder.path, owners: owners) && holds(real, owners: owners)
    }

    /// The last folder may be open for writing, like /Applications: that only lets others swap the item itself, and a move
    /// never follows an item that is a link.
    private static func holds(_ path: String, owners: Set<uid_t>) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        for count in 0...parts.count {
            guard let item = FileIdentity(path: "/" + parts.prefix(count).joined(separator: "/")), owners.contains(item.owner)
            else { return false }
            let othersWrite = item.mode & (S_IWGRP | S_IWOTH) != 0 && item.mode & S_ISVTX == 0
            if count < parts.count, item.isFolder, othersWrite { return false }
        }
        return true
    }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}

/// Chooses a unique destination in the Trash of the item's own volume, so that a move is always one rename.
enum TrashLocation {
    static func destination(for source: URL, env: AppEnvironment) -> URL? {
        guard let item = FileIdentity(path: source.path) else { return nil }
        let folders = [env.trashDirectory] + [mountPoint(source.deletingLastPathComponent().path)].compactMap { mount in
            mount.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(".Trashes/\(env.uid)", isDirectory: true) }
        }
        for folder in folders {
            guard let trash = FileIdentity(path: folder.path), trash.isFolder, trash.device == item.device else { continue }
            return folder.appendingPathComponent("\(UUID().uuidString)-\(source.lastPathComponent)")
        }
        return nil
    }

    private static func mountPoint(_ path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return withUnsafePointer(to: &info.f_mntonname) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }
}

enum LaunchJobStopper {
    /// `launchctl print` on something that is not loaded. Every other error means: not known.
    static let notFound: Int32 = 113

    /// The service a file in a LaunchAgents or LaunchDaemons folder describes; nil for any other file.
    static func job(at url: URL, env: AppEnvironment) -> LaunchJob? {
        guard url.pathExtension.lowercased() == "plist" else { return nil }
        let folder = url.standardizedFileURL.deletingLastPathComponent().path
        for (library, name, domain) in [
            (env.systemLibrary, "LaunchDaemons", LaunchJob.Domain.systemDaemon),
            (env.systemLibrary, "LaunchAgents", .systemAgent), (env.userLibrary, "LaunchAgents", .userAgent),
        ] where folder == library.appendingPathComponent(name).standardizedFileURL.path {
            return LaunchdScanner.parseJob(at: url, domain: domain)
        }
        return nil
    }

    static func target(_ job: LaunchJob, env: AppEnvironment) -> String {
        job.domain == .systemDaemon ? "system/\(job.label)" : "gui/\(env.uid)/\(job.label)"
    }

    /// True when the service is certainly not running afterwards.
    static func stop(target: String, env: AppEnvironment) -> Bool {
        func launchctl(_ verb: String) -> Int32 {
            env.runner.run(executable: env.runtimeTools.launchctl, arguments: [verb, target], timeout: 20).status
        }
        let state = launchctl("print")
        guard state == 0 else { return state == notFound }
        if launchctl("bootout") == 0 { return true }
        // `bootout` can answer "in progress" and still succeed a moment later.
        for _ in 0..<5 {
            if launchctl("print") == notFound { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }
}
