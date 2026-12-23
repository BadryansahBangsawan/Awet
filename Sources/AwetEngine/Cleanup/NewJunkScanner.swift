import AwetCore
import Foundation

/// Finds the places `ScanEngine` does not cover: browser and Electron
/// caches inside Application Support, the per-user `/var/folders` cache and
/// temp roots, the stores of package tools, simulators, device updates, and Android emulators.
struct NewJunkScanner: Sendable {
    let home: URL
    let now: Date
    let varFolderRoots: [URL]
    let appSupportRoot: URL
    /// What `simctl` says about simulators that cannot start anymore. Nil without Xcode.
    let unavailableSimulators: @Sendable () -> String?

    init(
        home: URL, now: Date, varFolderRoots: [URL] = VarFolderPolicy.defaultRoots,
        unavailableSimulators: @escaping @Sendable () -> String? = NewJunkScanner.askSimctl
    ) {
        self.home = home.standardizedFileURL
        self.now = now
        self.varFolderRoots = varFolderRoots
        self.unavailableSimulators = unavailableSimulators
        appSupportRoot = self.home.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    // MARK: - Browser and Electron caches

    /// One item per app, with every cache folder of that app.
    func scanApplicationSupportCaches() -> [FoundItem] {
        let claimed = ScanEngine.rootsClaimedByAITools(home: home.path, under: appSupportRoot.path)
        let found = applicationSupportFolders()
        var foldersByApp: [String: [URL]] = [:]
        for folder in found.caches where !claimed.contains(folder.path) {
            foldersByApp[appKey(for: folder), default: []].append(folder)
        }
        let caches = foldersByApp.compactMap { key, folders -> FoundItem? in
            let paths = folders.sorted { $0.path < $1.path }
            let measures = FileSizeCalculator.measure(paths)
            let bytes = measures.reduce(Int64(0)) { $0.saturatedSum($1.bytes) }
            guard bytes > 0, let owner = CacheOwner.of(path: paths[0].path, home: home) else { return nil }
            let item = JunkItem(
                id: "appsupport-cache|\(key)", name: owner.displayName, bundleID: owner.bundleID, paths: paths,
                bytes: bytes, method: .permanent, suggested: true
            )
            return FoundItem(item, kind: .cache, measures: measures, category: .userCache).named(after: home)
        }
        return caches + crashReports(found.reports)
    }

    /// Reports an app already handed in or gave up on. Nothing makes them again, so they are only shown.
    private func crashReports(_ folders: [URL]) -> [FoundItem] {
        let filled = zip(folders, FileSizeCalculator.measure(folders)).filter { $0.1.bytes > 0 }.sorted { $0.0.path < $1.0.path }
        guard let first = filled.first else { return [] }
        let item = JunkItem(
            id: "crashpad|\(first.0.path)", name: t("Log crash aplikasi"), paths: filled.map(\.0),
            bytes: filled.reduce(0) { $0 + $1.1.bytes }, method: .trash, suggested: false,
            note: t("Catatan app yang pernah crash. Nggak dibikin ulang, tapi app-nya nggak butuh lagi."))
        return [FoundItem(item, kind: .cache, measures: filled.map(\.1), category: .userCache)]
    }

    private func applicationSupportFolders() -> (caches: [URL], reports: [URL]) {
        guard let enumerator = FileManager().enumerator(
            at: appSupportRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return ([], []) }
        var caches: [URL] = [], reports: [URL] = []
        var hasMore = true
        while hasMore, !Task.isCancelled {
            autoreleasepool {
                guard let url = enumerator.nextObject() as? URL else {
                    hasMore = false
                    return
                }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { return }
                if Self.userData.contains(url.lastPathComponent) || ProviderPaths.isProviderOwned(url.path, homeDirectory: home) {
                    enumerator.skipDescendants()
                } else if isCacheFolder(url) {
                    // Same spelling as `home`: /private/var is /var.
                    caches.append(url.standardizedFileURL)
                    enumerator.skipDescendants()
                } else if isFinishedReports(url) {
                    reports.append(url.standardizedFileURL)
                    enumerator.skipDescendants()
                } else if enumerator.level >= 5 {
                    // Caches sit a few levels below the app folder, never this deep.
                    enumerator.skipDescendants()
                }
            }
        }
        return (caches, reports)
    }

    /// What a Chromium profile keeps for the user: logins, drafts, offline files. Never looked into.
    private static let userData: Set<String> = [
        "Local Storage", "IndexedDB", "Cookies", "Session Storage", "databases", "File System", "WebStorage", "Extensions",
        "Local Extension Settings", "Sync Extension Settings", "blob_storage",
    ]
    /// Only Chromium uses these names.
    private static let chromiumCaches: Set<String> = [
        "GPUCache", "Code Cache", "DawnCache", "DawnWebGPUCache", "DawnGraphiteCache", "GraphiteDawnCache", "GrShaderCache",
        "GPUPersistentCache", "CachedExtensionVSIXs", "component_crx_cache", "extensions_crx_cache",
    ]
    /// Any app can call a folder this, so a Chromium profile has to be around it.
    private static let commonNames: Set<String> = ["Cache", "Cache.noindex", "CachedData", "ShaderCache"]
    private static let profileMarks = ["Local Storage", "Local State", "Network Persistent State"]

    private func isCacheFolder(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if Self.chromiumCaches.contains(name) { return true }
        let parent = url.deletingLastPathComponent()
        if name == "CacheStorage" || name == "ScriptCache" { return parent.lastPathComponent == "Service Worker" }
        return Self.commonNames.contains(name) && Self.profileMarks.contains {
            FileManager.default.fileExists(atPath: parent.appendingPathComponent($0).path)
        }
    }

    private func isFinishedReports(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        return url.lastPathComponent == "completed" && parent.lastPathComponent == "Crashpad"
            && FileManager.default.fileExists(atPath: parent.appendingPathComponent("settings.dat").path)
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
                guard !VarFolderPolicy.isOfMacOS(name) else { continue }
                let path = root.appendingPathComponent(name).path
                let built = VarFolderPolicy.builtCaches[name]
                let quietTime = VarFolderPolicy.quietTime(of: name)
                guard TmpJunkPolicy.isQuiet(path, now: now, for: quietTime) else { continue }
                let inspection = TmpJunkPolicy.inspect(path: path, now: now, quietFor: quietTime, fileManager: manager)
                guard inspection.isOfferable else { continue }
                let url = URL(fileURLWithPath: path)
                let size = FileSizeCalculator.privateSize(of: url) ?? inspection.size
                let item = JunkItem(
                    id: "varfolder|\(path)",
                    name: built ?? name,
                    paths: [url],
                    bytes: size,
                    method: .permanent,
                    suggested: built != nil,
                    note: built == nil ? t("Umurnya lebih dari 3 hari. Centang kalau mau dibersihkan.") : nil
                )
                let measure = FileSizeCalculator.Measure(bytes: size, lastWrite: inspection.newestModification)
                items.append(FoundItem(item, kind: .cache, measures: [measure], category: .systemJunk))
            }
        }
        // Tests and scripts leave tens of thousands of tiny folders here; a list that long helps nobody.
        guard items.count > Self.mostTemporaryItems else { return items }
        return Array(items.sorted { $0.item.bytes > $1.item.bytes }.prefix(Self.mostTemporaryItems))
    }

    private static let mostTemporaryItems = 200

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
            return FoundItem(item, kind: .aiTools, measures: [.init(bytes: found.1)], category: .systemJunk)
        }
    }

    /// Most sessions leave next to nothing; those would only make the list long.
    private static let smallestSession: Int64 = 1_000_000

    // MARK: - Package tools

    /// One item per tool, with all of its stores of that kind.
    func scanPackageStores(_ kind: JunkKind) -> [FoundItem] {
        var names: [String] = []
        var places: [String: [(store: PackageStore, folder: URL)]] = [:]
        for store in PackageStore.all where store.kind == kind {
            for folder in store.folders(home: home) {
                let key = "\(store.name) \(store.isTicked)"
                if places[key] == nil { names.append(key) }
                places[key, default: []].append((store, folder))
            }
        }
        return names.compactMap { name in
            guard let found = places[name], let store = found.first?.store, !Task.isCancelled else { return nil }
            let measures = FileSizeCalculator.measure(found.map(\.folder))
            let bytes = measures.reduce(Int64(0)) { $0.saturatedSum($1.bytes) }
            guard bytes > (store.isMinor ? Self.smallestMinorStore : 0) else { return nil }
            let item = JunkItem(
                id: "developer|\(found[0].folder.path)", name: store.name, paths: found.map(\.folder), bytes: bytes,
                method: store.method, suggested: store.isTicked, note: store.note)
            return FoundItem(item, kind: kind, measures: measures, category: .xcodeJunk)
        }
    }

    private static let smallestMinorStore: Int64 = 1_000_000

    /// Never ticked: a project outside the picked folders may still need one.
    func scanOldTools(_ kind: JunkKind, rustVersions: Set<String>?) -> [FoundItem] {
        OldToolVersions(home: home).leftovers(rustVersions: rustVersions).filter { $0.kind == kind }.compactMap { old in
            let measures = old.places.map { FileSizeCalculator.measure($0) }
            let bytes = measures.reduce(Int64(0)) { $0.saturatedSum($1.bytes) }
            guard bytes > 0 else { return nil }
            let item = JunkItem(
                id: "tool|\(old.places[0].path)", name: old.name, bundleID: old.bundleID, paths: old.places, bytes: bytes, method: .trash,
                suggested: false, note: old.note)
            return FoundItem(item, kind: kind, measures: measures, category: .xcodeJunk)
        }
    }

    // MARK: - Simulators and device updates

    static let askSimctl: @Sendable () -> String? = {
        guard SimulatorRuntimeSupport.isXcrunAvailable() else { return nil }
        let answer = SimulatorRuntimeSupport.runXcrun(["simctl", "list", "devices", "unavailable", "-j"])
        return answer.status == 0 ? answer.stdout : nil
    }

    static func simulatorFolder(home: String) -> String { home + "/Library/Developer/CoreSimulator/Devices" }

    /// Simulators whose iOS version was removed. They hold test data of the user, so they are only shown.
    func scanUnavailableSimulators() -> [FoundItem] {
        struct Answer: Decodable {
            struct Device: Decodable {
                let udid: String
                let name: String
                let isAvailable: Bool?
            }
            let devices: [String: [Device]]
        }
        let root = URL(fileURLWithPath: Self.simulatorFolder(home: home.path), isDirectory: true)
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: root.path),
              folders.contains(where: { UUID(uuidString: $0) != nil }),
              let text = unavailableSimulators(),
              let answer = try? JSONDecoder().decode(Answer.self, from: Data(text.utf8)) else { return [] }
        return answer.devices.sorted { $0.key < $1.key }.flatMap { runtime, devices in
            devices.compactMap { device -> FoundItem? in
                guard device.isAvailable == false, UUID(uuidString: device.udid) != nil, folders.contains(device.udid) else { return nil }
                let folder = root.appendingPathComponent(device.udid, isDirectory: true)
                let measure = FileSizeCalculator.measure(folder)
                guard measure.bytes > 0 else { return nil }
                // `com.apple.CoreSimulator.SimRuntime.iOS-17-0`
                let parts = (runtime.split(separator: ".").last ?? "").split(separator: "-")
                let system = ([parts.first.map(String.init) ?? "", parts.dropFirst().joined(separator: ".")]).joined(separator: " ")
                let item = JunkItem(
                    id: "simulator|\(folder.path)", name: "\(device.name) \(system)".trimmingCharacters(in: .whitespaces),
                    paths: [folder], bytes: measure.bytes, method: .trash, suggested: false,
                    note: t("Simulator ini nggak bisa dibuka lagi, versi sistemnya udah dihapus. Data tesnya ikut kebuang."))
                return FoundItem(item, kind: .developer, measures: [measure], category: .xcodeJunk)
            }
        }
    }

    static func deviceUpdateFolders(home: String) -> [String] {
        ["iPhone", "iPad", "iPod"].map { "\(home)/Library/iTunes/\($0) Software Updates" }
    }

    /// The system files Finder downloaded to update an iPhone or iPad.
    func scanDeviceUpdates() -> [FoundItem] {
        Self.deviceUpdateFolders(home: home.path).flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { name -> FoundItem? in
                guard name.lowercased().hasSuffix(".ipsw") else { return nil }
                let file = URL(fileURLWithPath: folder).appendingPathComponent(name)
                let measure = FileSizeCalculator.measure(file)
                guard measure.bytes > 0 else { return nil }
                let item = JunkItem(
                    id: "ipsw|\(file.path)", name: name, paths: [file], bytes: measure.bytes, method: .trash, suggested: false,
                    note: t("Update iPhone atau iPad yang udah didownload. Finder download lagi kalau perlu."))
                return FoundItem(item, kind: .installer, measures: [measure], category: .xcodeJunk)
            }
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
            items.append(FoundItem(item, kind: .largeFiles, measures: [.init(bytes: bytes)], category: .userCache))
        }
        return items
    }
}
