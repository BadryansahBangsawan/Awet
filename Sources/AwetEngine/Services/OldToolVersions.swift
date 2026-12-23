import AwetCore
import Foundation

/// Versions of developer tools that stayed on the disk after another one took over. Only a tool that says
/// itself which version it uses is looked at, and what is in use is never in the list.
struct OldToolVersions {
    struct Leftover {
        let name: String
        let note: String
        let places: [URL]
        var kind = JunkKind.developer
        var bundleID: String?
    }

    let home: URL
    /// Where the Android tools can be.
    let androidFolders: [URL]
    /// The programs running right now.
    let executables: [String]

    init(home: URL, executables: [String] = RunningApps.executables()) {
        self.home = home
        self.executables = executables
        // Homebrew's belong to the user of this Mac, never to the home folder of a test.
        let isOwnHome = home.resolvingSymlinksInPath() == FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let shared = isOwnHome ? ["/opt/homebrew/share/android-commandlinetools", "/usr/local/share/android-commandlinetools"] : []
        let known = [home.appendingPathComponent("Library/Android/sdk")] + shared.map { URL(fileURLWithPath: $0) }
        // One is often a link to another.
        self.androidFolders = known.map { $0.resolvingSymlinksInPath() }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// `rustVersions` are those projects ask for. Nil when nobody knows, and then no Rust is called old.
    func leftovers(rustVersions: Set<String>?) -> [Leftover] {
        (rust(asked: rustVersions) + claudeCode() + androidImages() + androidNDK() + codex() + omp() + apps()).filter { !$0.places.isEmpty }
    }

    /// Whether this path is a version of a tool, so `isLeftover` decides about it.
    func owns(_ path: String) -> Bool {
        let folders = [rustFolder, claudeFolder] + androidFolders.flatMap { [$0.appendingPathComponent("ndk"), images(in: $0)] }
        return (folders + codexFolders + [ompNatives, ompBrowsers]).contains { path.hasPrefix($0.path + "/") } || appVersions.owns(path)
    }

    /// Asked again right before it goes: the version may be in use by now.
    func isLeftover(_ path: String) -> Bool {
        leftovers(rustVersions: []).contains { $0.places.contains { $0.path == path } }
    }

    private func isRunning(_ place: URL) -> Bool {
        executables.contains { $0 == place.path || $0.hasPrefix(place.path + "/") }
    }

    /// Real files and folders, no links.
    private func entries(_ folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .filter { !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }
            .filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false }
    }

    private static func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// The value of `key = "value"` or `key=value`.
    private static func value(of key: String, in line: Substring) -> String? {
        let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts[0].trimmingCharacters(in: ["\""]) == key else { return nil }
        // A note may follow the closing quote.
        guard let quote = parts[1].first, "\"'".contains(quote) else { return parts[1] }
        return parts[1].dropFirst().prefix { $0 != quote }.description
    }

    // MARK: Rust

    private var rustFolder: URL { home.appendingPathComponent(".rustup/toolchains") }

    /// Not the default, not one set for a folder, not `stable` and the like, and not one a project asks for.
    private func rust(asked: Set<String>?) -> [Leftover] {
        guard let asked, let settings = Self.text(home.appendingPathComponent(".rustup/settings.toml")) else { return [] }
        let lines = settings.split(separator: "\n")
        guard lines.contains(where: { Self.value(of: "default_toolchain", in: $0) != nil }) else { return [] }
        // Every value counts: the default, and the folders with a version of their own.
        let chosen = lines.compactMap { $0.split(separator: "=").last?.trimmingCharacters(in: [" ", "\"", "'"]) }
        return entries(rustFolder).filter { place in
            let name = place.lastPathComponent
            return Self.isFixedRust(name) && !(chosen + asked).contains { Self.matches(name, $0) } && !isRunning(place)
        }
        .map { place in
            let version = place.lastPathComponent.components(separatedBy: "-aarch64-").first?.components(separatedBy: "-x86_64-").first
            return Leftover(
                name: "Rust \(version ?? place.lastPathComponent)",
                note: t("Bukan versi yang dipakai sekarang. Rustup bisa masang lagi kalau ada proyek yang butuh."), places: [place])
        }
    }

    /// `1.88.0-…` and `nightly-2026-12-14-…` stay as they are; `stable` moves along by itself.
    private static func isFixedRust(_ name: String) -> Bool {
        let parts = name.split(separator: "-")
        guard let first = parts.first else { return false }
        if first.allSatisfy({ $0.isNumber || $0 == "." }) { return true }
        return first == "nightly" && parts.count > 3 && parts[1...3].allSatisfy { Int($0) != nil }
    }

    /// `1.88.0` asks for the folder `1.88.0-aarch64-apple-darwin`; to be safe, `1.88` does too.
    private static func matches(_ folder: String, _ version: String) -> Bool {
        folder == version || folder.hasPrefix(version + "-") || folder.hasPrefix(version + ".")
    }

    /// What the `rust-toolchain` files of projects ask for.
    static func rustVersions(askedIn files: [String]) -> Set<String> {
        Set(files.compactMap { file in
            guard let text = text(URL(fileURLWithPath: file)) else { return nil }
            let lines = text.split(separator: "\n")
            // The old form is only the version.
            return lines.lazy.compactMap { value(of: "channel", in: $0) }.first ?? lines.first?.trimmingCharacters(in: .whitespaces)
        })
    }

    // MARK: Claude Code

    private var claudeFolder: URL { home.appendingPathComponent(".local/share/claude/versions") }

    /// All but the one its command starts, and those still running.
    private func claudeCode() -> [Leftover] {
        let command = home.appendingPathComponent(".local/bin/claude")
        let current = command.resolvingSymlinksInPath()
        guard current.deletingLastPathComponent().path == claudeFolder.resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: current.path) else { return [] }
        let old = entries(claudeFolder).filter { $0.lastPathComponent != current.lastPathComponent && !isRunning($0) }
        return [
            Leftover(
                name: t("Claude Code lama"),
                note: t("Versi %@. Yang sekarang dan yang masih jalan nggak ikut.", old.map(\.lastPathComponent).joined(separator: ", ")),
                places: old)
        ]
    }

    // MARK: Codex and omp

    /// Its command and its background service each keep their own releases.
    private var codexFolders: [URL] {
        ["standalone", "app-server-daemon"].map { home.appendingPathComponent(".codex/packages/\($0)/releases") }
    }

    /// All but the release `current` leads to, and those still running.
    private func codex() -> [Leftover] {
        codexFolders.flatMap { folder -> [Leftover] in
            let current = folder.deletingLastPathComponent().appendingPathComponent("current").resolvingSymlinksInPath()
            guard current.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path,
                  FileManager.default.fileExists(atPath: current.path) else { return [] }
            return entries(folder).filter { $0.lastPathComponent != current.lastPathComponent && !isRunning($0) }.map { place in
                let version = place.lastPathComponent.split(separator: "-").first.map(String.init) ?? place.lastPathComponent
                return Leftover(
                    name: "Codex \(version)", note: t("Versi lama. Yang dipakai sekarang nggak ikut."), places: [place], kind: .aiTools)
            }
        }
    }

    private var ompNatives: URL { home.appendingPathComponent(".omp/natives") }
    private var ompBrowsers: URL { home.appendingPathComponent(".omp/puppeteer/chrome") }

    /// The newest stays: omp unpacks its own version again when it is missing.
    private func omp() -> [Leftover] {
        func isVersion(_ text: some StringProtocol) -> Bool { text.contains(".") && text.allSatisfy { $0.isNumber || $0 == "." } }
        let natives = entries(ompNatives).filter { isVersion($0.lastPathComponent) }.dropLast()
        // `mac_arm-157.0.8103.78`, one row of versions for each kind of Mac.
        let browsers = Dictionary(grouping: entries(ompBrowsers).filter { place in
            let parts = place.lastPathComponent.split(separator: "-")
            return parts.count == 2 && isVersion(parts[1]) && place.hasDirectoryPathOnDisk
        }) { $0.lastPathComponent.split(separator: "-")[0] }.values.flatMap { $0.dropLast() }
        let old = (natives + browsers).filter { !isRunning($0) }
        let names = old.map { $0.lastPathComponent.split(separator: "-").last.map(String.init) ?? $0.lastPathComponent }
        return [
            Leftover(
                name: t("omp lama"), note: t("Versi %@. Yang sekarang dan yang masih jalan nggak ikut.", names.joined(separator: ", ")),
                places: old, kind: .aiTools)
        ]
    }

    // MARK: Apps that keep their versions in Application Support

    private var appVersions: OldAppVersions { OldAppVersions(home: home, isRunning: isRunning) }

    private func apps() -> [Leftover] {
        appVersions.all().map { copy in
            Leftover(
                name: t("%@ lama", copy.app), note: t("Versi %@. App-nya udah pakai versi yang lebih baru.", copy.folder.lastPathComponent),
                places: [copy.folder], kind: .cache, bundleID: copy.bundleID)
        }
    }

    // MARK: Android

    private func images(in android: URL) -> URL { android.appendingPathComponent("system-images") }

    /// System images no emulator starts from.
    private func androidImages() -> [Leftover] {
        let used = emulatorImages()
        return androidFolders.flatMap { android in
            entries(images(in: android)).flatMap(entries).flatMap(entries).compactMap { image -> Leftover? in
                let parts = image.pathComponents.suffix(4)
                guard !used.contains(parts.joined(separator: "/")), !isRunning(image),
                      FileManager.default.fileExists(atPath: image.appendingPathComponent("system.img").path)
                else { return nil }
                let version = image.pathComponents.suffix(3).first?.replacingOccurrences(of: "android-", with: "Android ") ?? ""
                return Leftover(
                    name: t("Emulator %@", version),
                    note: t("Nggak ada emulator kamu yang pakai. Android Studio bisa download lagi."), places: [image])
            }
        }
    }

    /// `system-images/android-36/google_apis/arm64-v8a` of every emulator.
    private func emulatorImages() -> Set<String> {
        let folder = home.appendingPathComponent(".android/avd")
        let files = entries(folder)
        let linked = files.filter { $0.pathExtension == "ini" }.compactMap { file in
            Self.text(file)?.split(separator: "\n").lazy.compactMap { Self.value(of: "path", in: $0) }.first
        }
        let emulators = Set(files.filter { $0.pathExtension == "avd" }.map(\.path) + linked)
        let lines = emulators.compactMap { Self.text(URL(fileURLWithPath: $0).appendingPathComponent("config.ini")) }
            .flatMap { $0.split(separator: "\n") }
        return Set(lines.compactMap { line in
            (Self.value(of: "image.sysdir.1", in: line) ?? Self.value(of: "image.sysdir.2", in: line))
                .map { $0.split(separator: "/").joined(separator: "/") }
        })
    }

    /// Projects do not have to name theirs, so the newest stays and the others are only shown.
    private func androidNDK() -> [Leftover] {
        androidFolders.flatMap { android in
            entries(android.appendingPathComponent("ndk")).dropLast().filter { !isRunning($0) }.map { place in
                Leftover(
                    name: "Android NDK \(place.lastPathComponent)",
                    note: t("Ada versi yang lebih baru. Gradle bisa download lagi kalau ada proyek yang butuh."), places: [place])
            }
        }
    }
}

private extension URL {
    var hasDirectoryPathOnDisk: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
}
