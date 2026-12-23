import Foundation

/// Older copies of an app that updates itself inside its Application Support folder, such as Discord's
/// `app-0.0.429` beside `phoenix-2.0.101989`. The disk has to prove that a copy is unused: a newer copy of the
/// same app lies next to it, nothing runs from it, no link leads to it, and no file of the app names its version.
struct OldAppVersions {
    struct Copy {
        let app: String
        let bundleID: String
        let folder: URL
    }

    let home: URL
    let isRunning: (URL) -> Bool

    private var support: URL { home.appendingPathComponent("Library/Application Support", isDirectory: true) }

    /// Whether this is a folder this type decides about.
    func owns(_ path: String) -> Bool {
        let folder = URL(fileURLWithPath: path)
        return folder.deletingLastPathComponent().deletingLastPathComponent().path == support.path
            && Self.version(folder.lastPathComponent) != nil
    }

    func all() -> [Copy] { Self.names(in: support).flatMap { unused(in: support.appendingPathComponent($0)) } }

    /// `0.0.427`, `app-0.0.429`, `phoenix-2.0.101989`
    private static func version(_ name: String) -> [Int]? {
        let number = name.split(separator: "-", omittingEmptySubsequences: false)
        guard let last = number.last, number.count <= 2, number.count == 1 || number[0].allSatisfy(\.isLetter) else { return nil }
        let parts = last.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return (2...4).contains(parts.count) && !parts.contains(nil) ? parts.compactMap { $0 } : nil
    }

    private func unused(in folder: URL) -> [Copy] {
        let versions = Self.names(in: folder).compactMap { name -> (folder: URL, version: [Int], bundleID: String, app: String)? in
            guard let version = Self.version(name) else { return nil }
            let place = folder.appendingPathComponent(name, isDirectory: true)
            guard !Self.isLink(place), let app = Self.names(in: place).first(where: { $0.hasSuffix(".app") }),
                  let bundleID = Self.bundleID(of: place.appendingPathComponent(app)) else { return nil }
            return (place, version, bundleID, String(app.dropLast(4)))
        }
        guard versions.count > 1 else { return [] }
        let hints = Hints(folder: folder, home: home)
        return versions.filter { old in
            let isReplaced = versions.contains { $0.bundleID == old.bundleID && old.version.lexicographicallyPrecedes($0.version) }
            return isReplaced && !isRunning(old.folder) && !hints.mention(old.folder)
        }
        .map { Copy(app: $0.app, bundleID: $0.bundleID, folder: $0.folder) }
    }

    /// An app that can really start.
    private static func bundleID(of app: URL) -> String? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let program = info["CFBundleExecutable"] as? String,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/\(program)").path)
        else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// Everything outside a version folder that could still lead to it.
    private struct Hints {
        private var links: [String] = []
        private var texts: [String] = []

        /// State files are short; a longer one is a log or a database.
        private static let longestFile = 64 * 1024
        private static let endings: Set<String> = ["", "json", "toml", "plist", "ini", "cfg", "conf", "txt", "yml", "yaml", "xml"]

        init(folder: URL, home: URL) {
            read(folder, goesDeeper: true)
            for place in ["Library/LaunchAgents", ".local/bin", "bin", "Applications"] {
                read(home.appendingPathComponent(place), goesDeeper: false)
            }
        }

        private mutating func read(_ folder: URL, goesDeeper: Bool) {
            for name in OldAppVersions.names(in: folder) {
                let url = folder.appendingPathComponent(name)
                if OldAppVersions.isLink(url) {
                    links.append(url.resolvingSymlinksInPath().path)
                    continue
                }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values?.isDirectory == true {
                    if goesDeeper, OldAppVersions.version(name) == nil { read(url, goesDeeper: false) }
                } else if Self.endings.contains(url.pathExtension.lowercased()), let size = values?.fileSize, size <= Self.longestFile,
                          let data = try? Data(contentsOf: url) {
                    texts.append(String(decoding: data, as: UTF8.self))
                }
            }
        }

        func mention(_ version: URL) -> Bool {
            let path = version.resolvingSymlinksInPath().path
            if links.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { return true }
            let number = version.lastPathComponent.split(separator: "-").last.map(String.init) ?? version.lastPathComponent
            return texts.contains { Self.names(number, in: $0) }
        }

        /// `0.0.42` is not named by `0.0.429` or `10.0.42`.
        private static func names(_ number: String, in text: String) -> Bool {
            let pattern = "(?<![0-9.])" + NSRegularExpression.escapedPattern(for: number) + "(?![0-9])"
            return text.range(of: pattern, options: .regularExpression) != nil
        }
    }
}
