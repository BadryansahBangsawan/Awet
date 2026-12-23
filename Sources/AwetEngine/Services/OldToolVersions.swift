import AwetCore
import Foundation

/// Versions of developer tools that stayed on the disk after another one took over. Only a tool that says
/// itself which version it uses is looked at, and what is in use is never in the list.
struct OldToolVersions {
    struct Leftover {
        let name: String
        let note: String
        let places: [URL]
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

    /// `projects` are folders to search for projects that ask for a version of their own.
    func leftovers(projects: [URL]) -> [Leftover] {
        (rust(projects: projects) + claudeCode() + androidImages() + androidNDK()).filter { !$0.places.isEmpty }
    }

    /// Whether this path is a version of a tool, so `isLeftover` decides about it.
    func owns(_ path: String) -> Bool {
        let folders = [rustFolder, claudeFolder] + androidFolders.flatMap { [$0.appendingPathComponent("ndk"), images(in: $0)] }
        return folders.contains { path.hasPrefix($0.path + "/") }
    }

    /// Asked again right before it goes: the version may be in use by now.
    func isLeftover(_ path: String) -> Bool {
        leftovers(projects: []).contains { $0.places.contains { $0.path == path } }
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
        return parts[1].trimmingCharacters(in: ["\"", "'"])
    }

    // MARK: Rust

    private var rustFolder: URL { home.appendingPathComponent(".rustup/toolchains") }

    /// Not the default, not one set for a folder, not `stable` and the like, and not one a project asks for.
    private func rust(projects: [URL]) -> [Leftover] {
        guard let settings = Self.text(home.appendingPathComponent(".rustup/settings.toml")) else { return [] }
        let lines = settings.split(separator: "\n")
        guard lines.contains(where: { Self.value(of: "default_toolchain", in: $0) != nil }) else { return [] }
        // Every value counts: the default, and the folders with a version of their own.
        let chosen = lines.compactMap { $0.split(separator: "=").last?.trimmingCharacters(in: [" ", "\"", "'"]) }
        let old = entries(rustFolder).filter { place in
            let name = place.lastPathComponent
            return Self.isFixedRust(name) && !chosen.contains { Self.matches(name, $0) } && !isRunning(place)
        }
        guard !old.isEmpty else { return [] }
        let asked = rustVersions(in: projects)
        return old.filter { place in !asked.contains { Self.matches(place.lastPathComponent, $0) } }.map { place in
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

    private func rustVersions(in projects: [URL]) -> Set<String> {
        let files = FolderReader.read(projects.map(\.path), collecting: [String]()) { files, place, entry in
            if entry.kind == .file, ["rust-toolchain", "rust-toolchain.toml"].contains(entry.name) {
                files.append(place.folder + "/" + entry.name)
            }
            return entry.kind == .folder && ![".git", ".Trash", ".Trashes"].contains(entry.name)
                && !ProjectJunkFinder.isBuildFolder(entry.name)
        }
        return Set(files.joined().compactMap { file in
            guard let text = Self.text(URL(fileURLWithPath: file)) else { return nil }
            let lines = text.split(separator: "\n")
            // The old form is only the version.
            return lines.lazy.compactMap { Self.value(of: "channel", in: $0) }.first
                ?? lines.first?.trimmingCharacters(in: .whitespaces)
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
