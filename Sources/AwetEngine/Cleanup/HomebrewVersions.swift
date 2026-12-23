import Foundation

/// Old versions Homebrew still keeps. Homebrew itself says which they are and takes them away, so its own records
/// stay right.
struct HomebrewVersions: Sendable {
    /// `/opt/homebrew`
    let prefix: URL
    let brew: URL

    /// Only the user of this Mac has a Homebrew, never the home folder of a test.
    static func installed(home: URL) -> HomebrewVersions? {
        guard home.resolvingSymlinksInPath() == FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath() else { return nil }
        return ["/opt/homebrew", "/usr/local"].lazy.map { HomebrewVersions(prefix: URL(fileURLWithPath: $0)) }
            .first { FileManager.default.isExecutableFile(atPath: $0.brew.path) }
    }

    init(prefix: URL) {
        self.prefix = prefix
        brew = prefix.appendingPathComponent("bin/brew")
    }

    /// Asks Homebrew, which takes seconds, only when something is there in two versions.
    func old() async -> [URL] {
        guard hasSeveralVersions else { return [] }
        return await listed([])
    }

    /// Leaves everything when Homebrew would by now take more than what the user saw. Answers what is still there.
    func remove(_ kegs: [URL]) async -> [URL] {
        let names = Set(kegs.map { $0.deletingLastPathComponent().lastPathComponent }).sorted()
        let now = Set(await listed(names).map(\.path))
        if !now.isEmpty, now.isSubset(of: Set(kegs.map(\.path))) {
            _ = await run(["cleanup"] + names, timeout: 300)
        }
        return kegs.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private var hasSeveralVersions: Bool {
        func entries(_ folder: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }
        }
        return ["Cellar", "Caskroom"].flatMap { entries(prefix.appendingPathComponent($0)) }.contains { package in
            // Homebrew itself links `latest` to a version.
            entries(package).filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path)) == nil }.count > 1
        }
    }

    /// `Would remove: /opt/homebrew/Cellar/node/24.1.0 (2,012 files, 80MB)`. Its downloads have an item of their own.
    private func listed(_ names: [String]) async -> [URL] {
        guard let text = await run(["cleanup", "-n"] + names, timeout: 60) else { return [] }
        let start = "Would remove: "
        return text.split(separator: "\n").compactMap { line in
            guard line.hasPrefix(start) else { return nil }
            let path = line.dropFirst(start.count).components(separatedBy: " (").first ?? ""
            guard path.hasPrefix(prefix.path + "/") else { return nil }
            let parts = path.dropFirst(prefix.path.count + 1).split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, ["Cellar", "Caskroom"].contains(parts[0]), !parts.contains(".."), !parts.contains("") else { return nil }
            return URL(fileURLWithPath: path)
        }
    }

    private func run(_ arguments: [String], timeout: TimeInterval) async -> String? {
        // The settings of a terminal must not steer it.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("HOMEBREW_") }
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_AUTOREMOVE"] = "1"
        guard let answer = try? await BrewProcessRunner.run(
            executableURL: brew, arguments: arguments, timeout: timeout, environment: environment), answer.status == 0 else { return nil }
        return String(decoding: answer.stdout, as: UTF8.self)
    }
}
