import Darwin
import Foundation
import AwetCore

/// Finds leftovers whose owner app is no longer installed, by the id in their name, container metadata, service files and
/// system extensions. Never offered: what an installed app claims, what belongs to Apple, folders the user excluded, and
/// names that are not clearly an app id, such as `config.json`. Ticked only with a sign that an app was here and left: a
/// container it made, its installer record, or a service whose program is gone. An id that no app has proves nothing, because
/// command line tools have such folders too. When the same maker still has an app here, the item is not ticked either: shared
/// parts of its apps are named after the maker.
struct OrphanScanner {
    let env: AppEnvironment

    private struct Candidate {
        let identifier: String
        let url: URL
        let kind: LeftoverKind
        let layer: RootLayer
        /// Nil when the owner is not certain.
        let proof: String?
        let bytes: Int64?
    }

    func scan(installedSummaries: [InstalledAppSummary], measuresSizes: Bool = true) -> [OrphanGroup] {
        // Without a complete list of apps, everything would look like it belongs to none.
        guard !installedSummaries.isEmpty, env.appFoldersAreReadable else { return [] }
        var candidates: [Candidate] = []
        var seen: Set<String> = []
        /// Ids of apps that were here and are gone, in lower case.
        var goneApps: Set<String> = []
        let receipts = BundleEvidenceCollector(env: env)

        let excluded = env.excludedPaths()
        let jobs = LaunchdScanner.jobs(in: env)
        let programsInUse = Set(jobs.compactMap { ($0.program as NSString?)?.standardizingPath })

        func addCandidate(identifier: String, url: URL, kind: LeftoverKind, layer: RootLayer, proof: String? = nil, bytes: Int64? = nil) {
            let url = url.standardizedFileURL
            guard AppIdentifier.isValid(identifier), !isAppleIdentifier(identifier), !isOwned(identifier, by: installedSummaries),
                  PathGuard.refusal(for: url, env: env) == nil, !CleanupExclusions.excludes(url.path, paths: excluded),
                  seen.insert(url.path).inserted
            else { return }
            candidates.append(Candidate(
                identifier: identifier, url: url, kind: kind, layer: layer,
                proof: proof, bytes: bytes))
        }

        // Simple directories: one level.
        let simpleRoots: [(URL, LeftoverKind, RootLayer)] = [
            (env.userLibrary.appendingPathComponent("Caches", isDirectory: true), .cache, .surface),
            (env.userLibrary.appendingPathComponent("Logs", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true), .login, .deep),
            (env.userLibrary.appendingPathComponent("WebKit", isDirectory: true), .login, .deep),
            (env.userLibrary.appendingPathComponent("Saved Application State", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Preferences", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Containers", isDirectory: true), .login, .deep),
            (env.userLibrary.appendingPathComponent("Group Containers", isDirectory: true), .login, .deep),
            (env.userLibrary.appendingPathComponent("Application Scripts", isDirectory: true), .settings, .deep),
            (env.systemLibrary.appendingPathComponent("Caches", isDirectory: true), .cache, .surface),
            (env.systemLibrary.appendingPathComponent("Logs", isDirectory: true), .cache, .deep),
            (env.systemLibrary.appendingPathComponent("Preferences", isDirectory: true), .settings, .deep),
            (env.systemLibrary.appendingPathComponent("Application Support", isDirectory: true), .login, .deep),
            (env.systemLibrary.appendingPathComponent("PrivilegedHelperTools", isDirectory: true), .background, .root),
            (env.darwinCache, .cache, .root),
        ]
        for (directory, kind, layer) in simpleRoots {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            let isContainerDir = directory.lastPathComponent == "Containers"
                || directory.lastPathComponent == "Group Containers"
                || directory.lastPathComponent == "Application Scripts"
            for name in names.sorted() {
                let url = directory.appendingPathComponent(name)
                if name.hasPrefix(".") { continue }
                var identifier = derivedIdentifier(from: name)
                if isContainerDir, let metadata = UninstallSelection.containerMetadata(at: url),
                   let metaID = metadata.identifier, !metaID.isEmpty {
                    identifier = metaID
                    if let creator = metadata.creator {
                        if isAppleIdentifier(creator) || isOwned(creator, by: installedSummaries) { continue }
                        if AppIdentifier.isValid(creator) {
                            goneApps.formUnion([creator.lowercased(), AppIdentifier.owner(of: metaID).lowercased()])
                        }
                    }
                }
                addCandidate(identifier: AppIdentifier.owner(of: identifier), url: url, kind: kind, layer: layer)
            }
        }

        // Application Support, two levels deep.
        let support = env.userLibrary.appendingPathComponent("Application Support", isDirectory: true)
        for vendor in (try? FileManager.default.contentsOfDirectory(atPath: support.path))?.sorted() ?? [] where !vendor.hasPrefix(".") {
            let folder = support.appendingPathComponent(vendor)
            if AppIdentifier.isValid(vendor) {
                addCandidate(identifier: vendor, url: folder, kind: .login, layer: .deep)
                continue
            }
            // Inside the folder of an installed app everything belongs to that app.
            if installedSummaries.contains(where: { $0.claimedNames.contains(vendor.lowercased()) }) { continue }
            for child in (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? [] {
                addCandidate(identifier: child, url: folder.appendingPathComponent(child), kind: .login, layer: .deep)
            }
        }

        // Services only when their program is really gone. A service that still has its program works, whoever made it.
        for job in jobs where isGone(job.program) && !jobOwnedByInstalledApp(job, installedSummaries: installedSummaries) {
            addCandidate(
                identifier: jobIdentifier(job), url: job.plistURL, kind: .background, layer: .root,
                proof: t("Program layanan latar ini udah nggak ada."), bytes: 0)
        }

        // Active system extensions with no installed app claiming them.
        let extensions = SystemExtensionScanner.installed(in: env).filter(\.active)
        for extensionInfo in extensions {
            let identifier = extensionInfo.bundleID
            guard AppIdentifier.isValid(identifier), !isAppleIdentifier(identifier) else { continue }
            guard !isOwned(identifier, by: installedSummaries) else { continue }
            let proof = t("Ekstensi sistem %@ masih aktif, padahal app-nya udah nggak ada.", identifier)
            if seen.insert("extension:" + identifier.lowercased()).inserted {
                candidates.append(Candidate(
                    identifier: identifier,
                    url: URL(fileURLWithPath: "/System/Library/Extensions/\(identifier)"),
                    kind: .systemExtension,
                    layer: .root,
                    proof: proof,
                    bytes: 0
                ))
            }
        }

        // Group into orphan groups by owner identifier.
        var groupsByID: [String: [Leftover]] = [:]
        var displayNames: [String: String] = [:]
        let makers = Set(installedSummaries.compactMap { InstalledAppSummaryBuilder.vendorPrefix($0.bundleID) })
        for id in Set(candidates.map { $0.identifier.lowercased() }).subtracting(goneApps)
        where receipts.recordsAGoneApp(id) { goneApps.insert(id) }
        for candidate in candidates {
            // A helper that a service still runs may belong to a tool without an app.
            let isGoneApp = goneApps.contains(candidate.identifier.lowercased()) && !programsInUse.contains(candidate.url.path)
            let proof = candidate.proof ?? (isGoneApp ? t("App %@ udah nggak kepasang.", candidate.identifier) : nil)
            let key = candidate.identifier.lowercased()
            let size = candidate.bytes ?? (measuresSizes ? PrivateSize.total(of: candidate.url) : 0)
            let sharesMaker = InstalledAppSummaryBuilder.vendorPrefix(candidate.identifier).map(makers.contains) ?? false
            let leftover = Leftover(
                id: candidate.url.path,
                kind: candidate.kind,
                layer: candidate.layer,
                paths: candidate.kind == .systemExtension ? [] : [candidate.url],
                bytes: size,
                count: 1,
                ownership: sharesMaker ? .unclear : proof.map { .proven($0) } ?? .unclear
            )
            groupsByID[key, default: []].append(leftover)
            displayNames[key] = displayNames[key] ?? candidate.identifier
        }

        return groupsByID.map { key, leftovers in
            let sorted = leftovers.sorted(by: LeftoverOrder.isBefore)
            let identifier = displayNames[key] ?? key
            let isCertain = sorted.allSatisfy(\.tickedByDefault) && !sorted.allSatisfy { $0.kind == .systemExtension }
            return OrphanGroup(
                id: "orphan:" + key,
                name: displayName(for: identifier),
                bundleID: identifier,
                leftovers: sorted,
                suggested: isCertain
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Identifier and ownership rules

    private func derivedIdentifier(from name: String) -> String {
        var stem = name
        for ending in [".plist", ".savedstate", ".binarycookies", ".bom"] where stem.lowercased().hasSuffix(ending) {
            stem = String(stem.dropLast(ending.count))
        }
        // ByHost is <id>.<UUID>; without the UUID it groups with the app.
        if let dot = stem.lastIndex(of: "."), UUID(uuidString: String(stem[stem.index(after: dot)...])) != nil {
            stem = String(stem[..<dot])
        }
        return stem
    }

    /// Only "no such file" counts. A program on a disk that is not plugged in, or without a full path, may still be there.
    private func isGone(_ program: String?) -> Bool {
        guard let program, program.hasPrefix("/"), !program.hasPrefix("/Volumes/") else { return false }
        var info = stat()
        return lstat(program, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    private func isAppleIdentifier(_ value: String) -> Bool {
        let lower = value.lowercased()
        return PathGuard.belongsToAppleOrAwet(lower) || lower.hasPrefix("org.cups.") || lower.hasPrefix("org.swift.")
    }

    private func isOwned(_ identifier: String, by summaries: [InstalledAppSummary]) -> Bool {
        let lower = identifier.lowercased()
        for summary in summaries {
            let bundleID = summary.bundleID.lowercased()
            if lower == bundleID || lower.hasPrefix(bundleID + ".") || lower.contains(bundleID) {
                return true
            }
            if summary.claimedNames.contains(lower) { return true }
            // Discord is `com.hnc.Discord`, and its parts are named `com.discord.…`.
            if lower.split(separator: ".").dropFirst().contains(where: { summary.claimedNames.contains(String($0)) }) { return true }
        }
        // The app may live outside the Applications folders, on another disk for example.
        var parts = lower.split(separator: ".")
        while parts.count >= 2 {
            let known = env.appLocations(parts.joined(separator: "."))
            if known.contains(where: { FileIdentity(path: $0.path) != nil && !$0.path.contains("/.Trash") }) { return true }
            parts.removeLast()
        }
        return false
    }

    private func jobOwnedByInstalledApp(_ job: LaunchJob, installedSummaries: [InstalledAppSummary]) -> Bool {
        if let program = job.program {
            let path = (program as NSString).standardizingPath
            for summary in installedSummaries {
                let appPath = summary.url.standardizedFileURL.path
                if path == appPath || path.hasPrefix(appPath + "/") { return true }
            }
        }
        let label = job.label.lowercased()
        for summary in installedSummaries {
            let bundleID = summary.bundleID.lowercased()
            if label == bundleID || label.hasPrefix(bundleID + ".") { return true }
            if summary.claimedNames.contains(label) { return true }
        }
        if let program = job.program {
            let name = (program as NSString).lastPathComponent.lowercased()
            for summary in installedSummaries {
                let bundleID = summary.bundleID.lowercased()
                if name == bundleID || name.hasPrefix(bundleID + ".") { return true }
            }
        }
        return false
    }

    private func jobIdentifier(_ job: LaunchJob) -> String {
        if AppIdentifier.isValid(job.label) { return job.label }
        if let program = job.program {
            let name = (program as NSString).lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            if AppIdentifier.isValid(stem) { return stem }
        }
        return job.label
    }

    private func displayName(for identifier: String) -> String {
        let lower = identifier.lowercased()
        if lower.hasPrefix("group.") {
            return String(identifier.dropFirst("group.".count))
        }
        return identifier
    }
}

/// Tells an app id from an ordinary file name.
enum AppIdentifier {
    private static let endings: Set<String> = [
        "json", "ini", "db", "log", "txt", "xml", "plist", "sqlite", "store", "lock", "bak", "tmp", "old", "cfg", "conf", "yml",
        "yaml", "toml", "zip", "gz", "tar", "dmg", "pkg", "png", "jpg", "dat", "data", "cache", "ips", "crash", "diag", "csv",
        "html", "js", "py", "sh", "sock", "pid", "wal", "shm",
    ]
    private static let longDomains: Set<String> = ["info", "design", "software", "cloud", "studio", "tech", "tools"]

    /// Three or more parts that start with a domain, like `com.maker.app`.
    static func isValid(_ value: String) -> Bool {
        let parts = value.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, let last = parts.last,
              parts.allSatisfy({ part in
                  !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
              }),
              last.contains(where: \.isLetter), !endings.contains(String(last)), first != "tmp", first != "log"
        else { return false }
        return first.allSatisfy(\.isLetter) && ((2...3).contains(first.count) || longDomains.contains(String(first)))
    }

    /// `com.maker.app` of the group folders `group.com.maker.app` and `ABCDE12345.com.maker.app`.
    static func owner(of value: String) -> String {
        guard let dot = value.firstIndex(of: ".") else { return value }
        let first = value[..<dot]
        let isTeam = first.count == 10 && first.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
        guard isTeam || first.lowercased() == "group" else { return value }
        return owner(of: String(value[value.index(after: dot)...]))
    }
}

/// Removes leftovers the user chose, after a new look at the disk: only what a scan with the apps installed right now still
/// finds, and only while it is as certain as it was on screen.
struct OrphanCleaner {
    let env: AppEnvironment

    func remove(_ groups: [OrphanGroup], installedSummaries: [InstalledAppSummary]) async -> CleanResult {
        let now = OrphanScanner(env: env).scan(installedSummaries: installedSummaries, measuresSizes: false).flatMap(\.leftovers)
        let found = Dictionary(now.map { ($0.id, $0) }) { first, _ in first }
        var removal = Removal(env: env)
        var chosen: [Leftover] = []
        for leftover in groups.flatMap(\.leftovers) {
            if leftover.kind == .systemExtension {
                removal.fail(leftover.id, t("Ekstensi sistem cuma bisa dimatiin di Setelan Sistem > Umum > Item Masuk & Ekstensi."))
            } else if let current = found[leftover.id], current.tickedByDefault || !leftover.tickedByDefault {
                chosen.append(leftover)
            } else {
                for url in leftover.paths where FileIdentity(path: url.path) != nil {
                    removal.fail(url.path, t("Ini dipakai app yang masih kepasang, jadi dibiarin."))
                }
            }
        }
        let services = LaunchdScanner.jobs(in: env)
        for leftover in chosen.filter({ $0.kind == .background }) + chosen.filter({ $0.kind != .background }) {
            for url in leftover.paths { removal.add(url, services: services) }
        }
        if await removal.runAdmin() != nil { removal.runOwn() }
        return CleanResult(
            trashedBytes: chosen.filter { $0.paths.allSatisfy(removal.moved) }.reduce(0) { $0.saturatedSum($1.bytes) },
            failures: removal.failures, trashed: removal.trashed)
    }
}
