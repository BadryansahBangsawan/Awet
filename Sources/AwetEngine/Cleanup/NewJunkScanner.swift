import AwetCore
import Foundation

/// Finds the places `ScanEngine` does not cover: browser and Electron
/// caches inside Application Support, the per-user `/var/folders` cache and
/// temp roots, Gradle, Cargo and Maven caches, and Android emulators.
struct NewJunkScanner: Sendable {
    let home: URL
    let now: Date
    let varFolderRoots: [URL]
    let appSupportRoot: URL

    init(home: URL, now: Date, varFolderRoots: [URL] = VarFolderPolicy.defaultRoots) {
        self.home = home.standardizedFileURL
        self.now = now
        self.varFolderRoots = varFolderRoots
        appSupportRoot = self.home.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    // MARK: - Browser and Electron caches

    /// One item per app, with every cache folder of that app.
    func scanApplicationSupportCaches() -> [FoundItem] {
        let claimed = ScanEngine.rootsClaimedByAITools(home: home.path, under: appSupportRoot.path)
        var foldersByApp: [String: [URL]] = [:]
        for folder in applicationSupportCacheFolders() where !claimed.contains(folder.path) {
            foldersByApp[appKey(for: folder), default: []].append(folder)
        }
        return foldersByApp.compactMap { key, folders in
            let paths = folders.sorted { $0.path < $1.path }
            let sizes = paths.map { FileSizeCalculator.privateSize(of: $0) ?? 0 }
            let bytes = sizes.reduce(Int64(0)) { $0.saturatedSum($1) }
            guard bytes > 0, let owner = CacheOwner.of(path: paths[0].path, home: home) else { return nil }
            let item = JunkItem(
                id: "appsupport-cache|\(key)", name: owner.displayName, bundleID: owner.bundleID, paths: paths,
                bytes: bytes, method: .permanent, suggested: true
            )
            return FoundItem(item, kind: .cache, sizes: sizes, category: .userCache)
        }
    }

    private func applicationSupportCacheFolders() -> [URL] {
        guard let enumerator = FileManager().enumerator(
            at: appSupportRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }
        var folders: [URL] = []
        var hasMore = true
        while hasMore, !Task.isCancelled {
            autoreleasepool {
                guard let url = enumerator.nextObject() as? URL else {
                    hasMore = false
                    return
                }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { return }
                if ProviderPaths.isProviderOwned(url.path, homeDirectory: home) {
                    enumerator.skipDescendants()
                } else if isCacheFolder(url) {
                    // Same spelling as `home`: /private/var is /var.
                    folders.append(url.standardizedFileURL)
                    enumerator.skipDescendants()
                } else if enumerator.level >= 5 {
                    // Caches sit a few levels below the app folder, never this deep.
                    enumerator.skipDescendants()
                }
            }
        }
        return folders
    }

    private func isCacheFolder(_ url: URL) -> Bool {
        switch url.lastPathComponent {
        case "GPUCache", "Code Cache": return true
        case "CacheStorage": return url.deletingLastPathComponent().lastPathComponent == "Service Worker"
        default: return false
        }
    }

    /// "Google/Chrome" for a maker with several apps, else the app's own folder.
    private func appKey(for folder: URL) -> String {
        let parts = folder.path.dropFirst(appSupportRoot.path.count + 1).split(separator: "/").map(String.init)
        return parts.prefix(CacheOwner.isMakerFolder(parts[0]) && parts.count > 2 ? 2 : 1).joined(separator: "/")
    }

    // MARK: - /var/folders C and T

    func scanPerUserVarFolders() -> [FoundItem] {
        let manager = FileManager()
        var items: [FoundItem] = []
        let roots = VarFolderPolicy.normalizedRoots(varFolderRoots).map { URL(fileURLWithPath: $0, isDirectory: true) }
        for root in roots {
            guard manager.fileExists(atPath: root.path),
                  let names = try? manager.contentsOfDirectory(atPath: root.path) else { continue }
            for name in names {
                if Task.isCancelled { break }
                if name == ".DS_Store" || name == "." || name == ".." { continue }
                let path = root.appendingPathComponent(name).path
                let inspection = TmpJunkPolicy.inspect(path: path, now: now, fileManager: manager)
                guard inspection.isOfferable else { continue }
                let url = URL(fileURLWithPath: path)
                let size = FileSizeCalculator.privateSize(of: url) ?? inspection.size
                let item = JunkItem(
                    id: "varfolder|\(path)",
                    name: name,
                    paths: [url],
                    bytes: size,
                    method: .permanent,
                    suggested: false,
                    note: t("Umurnya lebih dari 3 hari. Centang kalau mau dibersihkan.")
                )
                items.append(FoundItem(item, kind: .cache, sizes: [size], category: .systemJunk))
            }
        }
        return items
    }

    // MARK: - Temporary files of coding agents

    /// One item per closed session. The history of the sessions is not in here.
    func scanAgentSessions(in roots: [String]) -> [FoundItem] {
        let folders = AgentSessionFolder.all(in: roots)
        guard !folders.isEmpty else { return [] }
        let open = OpenAgentSessions.read(home: home.path)
        let closed = folders.compactMap { folder -> (AgentSessionFolder, lastUsed: Date)? in
            guard !Task.isCancelled, !open.contains(folder) else { return nil }
            let inspection = TmpJunkPolicy.inspect(path: folder.path, now: now, quietFor: open.quietTime(for: folder))
            guard inspection.isOfferable, let lastUsed = inspection.newestModification else { return nil }
            return (folder, lastUsed)
        }
        let urls = closed.map { URL(fileURLWithPath: $0.0.path) }
        return zip(closed, zip(urls, FileSizeCalculator.directorySizes(of: urls))).compactMap { session, found in
            guard found.1 >= Self.smallestSession else { return nil }
            let date = AIToolCleanupCatalog.sessionDateText(session.lastUsed)
            // Without a project of its own a session is easier to tell by its day.
            let isInProject = ![nil, "-", home.path.replacingOccurrences(of: "/", with: "-")].contains(session.0.project)
            let project = isInProject ? session.0.project.map(AIToolCleanupCatalog.projectDisplayName(fromEncodedDirectory:)) : nil
            let item = JunkItem(
                id: "agent|\(session.0.path)", name: t("Sementara %@", project ?? date), paths: [found.0], bytes: found.1,
                method: .trash, suggested: false,
                note: t("File sementara sesi yang udah ditutup. Terakhir dipakai %@.", date))
            return FoundItem(item, kind: .aiTools, sizes: [found.1], category: .systemJunk)
        }
    }

    /// Most sessions leave next to nothing; those would only make the list long.
    private static let smallestSession: Int64 = 1_000_000

    // MARK: - Developer package caches

    func scanDeveloperCaches() -> [FoundItem] {
        struct Candidate {
            let name: String
            let relative: String
            let suggested: Bool
            let method: RemovalMethod
            let note: String?
        }
        let candidates = [
            Candidate(name: "Gradle", relative: ".gradle/caches", suggested: true, method: .permanent, note: nil),
            Candidate(name: "Cargo", relative: ".cargo/registry", suggested: true, method: .permanent, note: nil),
            Candidate(name: "Maven", relative: ".m2/repository", suggested: false, method: .trash,
                      note: t("Bisa dipakai build lokal, jadi nggak dicentang otomatis.")),
        ]
        var items: [FoundItem] = []
        for candidate in candidates {
            let url = home.appendingPathComponent(candidate.relative, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard FileManager().fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  let bytes = FileSizeCalculator.privateSize(of: url), bytes > 0 else { continue }
            let item = JunkItem(
                id: "developer|\(url.path)",
                name: candidate.name,
                paths: [url],
                bytes: bytes,
                method: candidate.method,
                suggested: candidate.suggested,
                note: candidate.note
            )
            items.append(FoundItem(item, kind: .developer, sizes: [bytes], category: .xcodeJunk))
        }
        return items
    }

    /// Never ticked: a project outside the picked folders may still need one.
    func scanOldTools(rustVersions: Set<String>?) -> [FoundItem] {
        OldToolVersions(home: home).leftovers(rustVersions: rustVersions).compactMap { old in
            let sizes = old.places.map { FileSizeCalculator.privateSize(of: $0) ?? 0 }
            let bytes = sizes.reduce(0, +)
            guard bytes > 0 else { return nil }
            let item = JunkItem(
                id: "tool|\(old.places[0].path)", name: old.name, paths: old.places, bytes: bytes, method: .trash,
                suggested: false, note: old.note)
            return FoundItem(item, kind: .developer, sizes: sizes, category: .xcodeJunk)
        }
    }

    // MARK: - Android emulators

    func scanAndroidAVD() -> [FoundItem] {
        let manager = FileManager()
        let root = home.appendingPathComponent(".android/avd", isDirectory: true)
        guard manager.fileExists(atPath: root.path),
              let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
        var folders: [URL] = []
        for name in names.sorted() {
            let url = root.appendingPathComponent(name)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            folders.append(url)
        }
        if folders.isEmpty, !names.isEmpty {
            folders = [root]
        }
        var items: [FoundItem] = []
        for folder in folders {
            let bytes = FileSizeCalculator.privateSize(of: folder) ?? 0
            let item = JunkItem(
                id: "avd|\(folder.path)",
                name: folder.lastPathComponent,
                paths: [folder],
                bytes: bytes,
                method: .trash,
                suggested: false,
                note: t("Isinya data emulator Android. Hapus cuma kalau emulatornya udah nggak dipakai.")
            )
            items.append(FoundItem(item, kind: .largeFiles, sizes: [bytes], category: .userCache))
        }
        return items
    }
}
