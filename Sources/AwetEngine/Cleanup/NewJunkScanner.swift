import AppKit
import AwetCore
import Darwin
import Foundation

/// Finds the places the old Sift scanner did not cover: browser and Electron
/// caches inside Application Support, the per-user `/var/folders` cache and
/// temp roots, Gradle, Cargo and Maven caches, and Android emulators.
struct NewJunkScanner: Sendable {
    let home: URL
    let now: Date
    let runningIdentifiers: Set<String>
    let varFolderRoots: [URL]
    let appSupportRoot: URL

    init(
        home: URL,
        now: Date,
        runningIdentifiers: Set<String>,
        varFolderRoots: [URL] = VarFolderPolicy.defaultRoots
    ) {
        self.home = home.standardizedFileURL
        self.now = now
        self.runningIdentifiers = Set(runningIdentifiers.map { $0.lowercased() })
        self.varFolderRoots = varFolderRoots
        appSupportRoot = self.home.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// Bundle identifiers and names of apps running right now. Captured on the
    /// main actor before the background scan starts.
    static func runningAppIdentifiers() -> Set<String> {
        var values: Set<String> = []
        for app in NSWorkspace.shared.runningApplications {
            if let bundleID = app.bundleIdentifier, !bundleID.isEmpty { values.insert(bundleID) }
            if let name = app.localizedName, !name.isEmpty { values.insert(name) }
        }
        return values
    }

    // MARK: - Browser and Electron caches

    func scanApplicationSupportCaches() -> [JunkItem] {
        let manager = FileManager()
        guard let enumerator = manager.enumerator(
            at: appSupportRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }

        struct Owner {
            var paths: [URL] = []
            var names: [String] = []
            var bundleID: String?
        }
        var owners: [String: Owner] = [:]
        var inspected = 0

        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            inspected += 1
            if inspected > 120_000 { break }
            let relative = relativeComponents(of: url, root: appSupportRoot)
            guard let name = relative.last else { continue }
            if relative.count > 6 {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values?.isDirectory == true else { continue }
            if ProviderPaths.isProviderOwned(url.path, homeDirectory: home) {
                enumerator.skipDescendants()
                continue
            }
            let parentName = relative.dropLast().last ?? ""
            let isCache = name == "GPUCache"
                || name == "Code Cache"
                || (name == "CacheStorage" && parentName == "Service Worker")
            guard isCache else {
                // Cache lists sit several levels below the app folder. A
                // deeper tree cannot hide another cache we promise to clean.
                if relative.count >= 5 { enumerator.skipDescendants() }
                continue
            }
            enumerator.skipDescendants()
            guard let owner = ownerInfo(relative: relative) else { continue }
            let key = owner.bundleID ?? owner.names.joined(separator: "/")
            guard !key.isEmpty else { continue }
            var existing = owners[key] ?? Owner()
            existing.paths.append(url)
            existing.names.append(contentsOf: owner.names)
            if existing.bundleID == nil { existing.bundleID = owner.bundleID }
            owners[key] = existing
        }

        var items: [JunkItem] = []
        for (key, owner) in owners.sorted(by: { $0.key < $1.key }) {
            let paths = owner.paths.sorted { $0.path < $1.path }
            let bytes = paths.reduce(Int64(0)) { total, path in
                guard let size = FileSizeCalculator.privateSize(of: path) else { return total }
                return total.saturatedSum(size)
            }
            guard bytes > 0 else { continue }
            let running = owner.names.contains { isRunning(name: $0) }
            let displayName = owner.names.last(where: { !$0.isEmpty }) ?? key
            let note = running ? "Tutup \(displayName) dulu supaya cache ini bisa dibersihkan." : nil
            items.append(JunkItem(
                id: "appsupport-cache|\(key)",
                name: displayName,
                bundleID: owner.bundleID,
                paths: paths,
                bytes: bytes,
                method: .permanent,
                suggested: !running,
                note: note
            ))
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    private func ownerInfo(relative: [String]) -> (names: [String], bundleID: String?)? {
        guard let cacheIndex = relative.firstIndex(where: {
            $0 == "GPUCache" || $0 == "Code Cache" || $0 == "Service Worker"
        }) else { return nil }
        var prefix = Array(relative.prefix(cacheIndex))
        while let last = prefix.last, last == "Default" || last.hasPrefix("Profile ") || last == "Cache"
        {
            prefix.removeLast()
        }
        guard !prefix.isEmpty else { return nil }
        let bundleID = prefix.first?.contains(".") == true ? prefix.first : nil
        var names = prefix
        if let bundleID, let index = names.firstIndex(of: bundleID) {
            names.remove(at: index)
            names.append(bundleID)
        }
        // Prefer the most specific folder name for display/running checks, and
        // keep the top-level one too so "Google/Chrome" still matches Chrome.
        let specific = names.last ?? prefix.last ?? ""
        if let first = prefix.first, first != specific { names.insert(first, at: 0) }
        return (names.filter { !$0.isEmpty }, bundleID)
    }

    private func isRunning(name: String) -> Bool {
        let key = name.lowercased()
        guard key.count >= 2 else { return false }
        if runningIdentifiers.contains(key) { return true }
        return runningIdentifiers.contains { identifier in
            identifier == key || identifier.contains(key) || key.contains(identifier)
        }
    }

    private func relativeComponents(of url: URL, root: URL) -> [String] {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return [] }
        return path.dropFirst(rootPath.count + 1).split(separator: "/").map(String.init)
    }

    // MARK: - /var/folders C and T

    func scanPerUserVarFolders() -> [JunkItem] {
        let manager = FileManager()
        var items: [JunkItem] = []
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
                items.append(JunkItem(
                    id: "varfolder|\(path)",
                    name: name,
                    paths: [url],
                    bytes: size,
                    method: .permanent,
                    suggested: false,
                    note: "Umurnya lebih dari 3 hari, jadi Awet nggak nyentangnya otomatis."
                ))
            }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    // MARK: - Developer package caches

    func scanDeveloperCaches() -> [JunkItem] {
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
                      note: "Bisa dipakai build lokal, jadi nggak dicentang otomatis."),
        ]
        var items: [JunkItem] = []
        for candidate in candidates {
            let url = home.appendingPathComponent(candidate.relative, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard FileManager().fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  let bytes = FileSizeCalculator.privateSize(of: url), bytes > 0 else { continue }
            items.append(JunkItem(
                id: "developer|\(url.path)",
                name: candidate.name,
                paths: [url],
                bytes: bytes,
                method: candidate.method,
                suggested: candidate.suggested,
                note: candidate.note
            ))
        }
        return items
    }

    // MARK: - Android emulators

    func scanAndroidAVD() -> [JunkItem] {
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
        var items: [JunkItem] = []
        for folder in folders {
            let bytes = FileSizeCalculator.privateSize(of: folder) ?? 0
            items.append(JunkItem(
                id: "avd|\(folder.path)",
                name: folder.lastPathComponent,
                paths: [folder],
                bytes: bytes,
                method: .trash,
                suggested: false,
                note: "Isinya data emulator Android. Hapus cuma kalau emulatornya udah nggak dipakai."
            ))
        }
        return items.sorted { $0.bytes > $1.bytes }
    }
}
