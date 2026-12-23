import Foundation
import AwetCore

struct AppBundleMeta: Equatable {
    let bundleID: String
    let name: String
    let displayName: String
    let version: String
    let executableName: String?
    let crProductDirName: String?
    let claimedNames: Set<String>
}

enum BundleMetadataReader {

    static func infoPlist(at appURL: URL) -> [String: Any]? {
        let candidates = [
            appURL.appendingPathComponent("Contents/Info.plist"),
            appURL.appendingPathComponent("Info.plist"),
        ]
        for candidate in candidates {
            guard let data = try? Data(contentsOf: candidate),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let dictionary = plist as? [String: Any]
            else { continue }
            return dictionary
        }
        return nil
    }

    static func read(at appURL: URL) -> AppBundleMeta? {
        guard let info = infoPlist(at: appURL) else { return nil }
        let fallbackName = appURL.deletingPathExtension().lastPathComponent
        let bundleID = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyID = (bundleID?.isEmpty == false) ? bundleID! : fallbackName
        let displayName = nonEmptyString(info["CFBundleDisplayName"]) ?? nonEmptyString(info["CFBundleName"]) ?? fallbackName
        let bundleName = nonEmptyString(info["CFBundleName"]) ?? displayName
        let executable = nonEmptyString(info["CFBundleExecutable"])
        let version = nonEmptyString(info["CFBundleShortVersionString"])
            ?? nonEmptyString(info["CFBundleVersion"])
            ?? ""
        let crProductDir = nonEmptyString(info["CrProductDirName"])

        var names: Set<String> = []
        func add(_ value: String?) {
            guard let value else { return }
            let lowered = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lowered.count >= 3 { names.insert(lowered) }
        }
        add(displayName)
        add(bundleName)
        add(executable)
        add(fallbackName)
        add(appURL.lastPathComponent)
        if let crProductDir {
            let cleaned = crProductDir.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            add(cleaned)
            add((cleaned as NSString).lastPathComponent)
        }

        return AppBundleMeta(
            bundleID: nonEmptyID,
            name: bundleName,
            displayName: displayName,
            version: version,
            executableName: executable,
            crProductDirName: crProductDir,
            claimedNames: names
        )
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Nested bundle identifiers (extensions, XPC services, helper apps). Parts of another maker, such as an updater many
    /// apps carry, say nothing about this app and are left out.
    static func nestedBundleIDs(in appURL: URL, primary: String) -> [String] {
        let bundleExtensions: Set<String> = ["app", "appex", "xpc", "systemextension"]
        var ids: Set<String> = []
        let primaryLower = primary.lowercased()
        guard let enumerator = FileManager.default.enumerator(
            at: appURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            guard bundleExtensions.contains(url.pathExtension.lowercased()) else {
                if enumerator.level >= 10 { enumerator.skipDescendants() }
                continue
            }
            if url.standardizedFileURL == appURL.standardizedFileURL { continue }
            enumerator.skipDescendants()
            guard let info = infoPlist(at: url),
                  let nested = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !nested.isEmpty,
                  nested.lowercased() != primaryLower
            else { continue }
            let vendor = InstalledAppSummaryBuilder.vendorPrefix(primary)
            guard nested.lowercased().hasPrefix(primaryLower + ".")
                || (vendor != nil && InstalledAppSummaryBuilder.vendorPrefix(nested) == vendor)
            else { continue }
            ids.insert(nested)
        }
        return ids.sorted()
    }
}

struct LaunchJob: Equatable, Sendable {
    enum Domain: String, Sendable {
        case userAgent
        case systemAgent
        case systemDaemon
    }

    let plistURL: URL
    let label: String
    let program: String?
    let domain: Domain
    var runsAtLoad = false

    /// It opens the app itself at login. Updaters and helpers with a job of their own do not count.
    func opens(_ app: URL) -> Bool {
        guard runsAtLoad, let program else { return false }
        let path = (program as NSString).standardizingPath
        return path == "/usr/bin/open" || path.hasPrefix(app.standardizedFileURL.path + "/Contents/MacOS/")
    }
}

enum LaunchdScanner {

    static func jobs(in env: AppEnvironment) -> [LaunchJob] {
        let directories: [(URL, LaunchJob.Domain)] = [
            (env.userLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .userAgent),
            (env.systemLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .systemAgent),
            (env.systemLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true), .systemDaemon),
        ]
        var result: [LaunchJob] = []
        for (directory, domain) in directories {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names.sorted() where name.lowercased().hasSuffix(".plist") {
                let url = directory.appendingPathComponent(name)
                result.append(parseJob(at: url, domain: domain))
            }
        }
        return result
    }

    static func parseJob(at url: URL, domain: LaunchJob.Domain) -> LaunchJob {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: url) else {
            // A plist that cannot be read still has a usable label from its
            // file name: callers match it with the same name rules.
            return LaunchJob(plistURL: url, label: stem, program: nil, domain: domain)
        }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any]
        else {
            return LaunchJob(plistURL: url, label: stem, program: nil, domain: domain)
        }
        let label = (dictionary["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? stem
        var program = dictionary["Program"] as? String
        if program?.isEmpty != false, let arguments = dictionary["ProgramArguments"] as? [String] {
            program = arguments.first { !$0.isEmpty }
        }
        if program?.isEmpty != false {
            program = dictionary["BundleProgram"] as? String
        }
        return LaunchJob(
            plistURL: url, label: label, program: program, domain: domain,
            runsAtLoad: dictionary["RunAtLoad"] as? Bool == true || dictionary["KeepAlive"] as? Bool == true)
    }

    static func programIsInsideBundle(_ program: String?, bundleURL: URL) -> Bool {
        guard let program, !program.isEmpty else { return false }
        let path = (program as NSString).standardizingPath
        let bundlePath = bundleURL.standardizedFileURL.path
        return path == bundlePath || path.hasPrefix(bundlePath + "/")
    }
}

struct PackageReceipt: Equatable, Sendable {
    let packageID: String
    let receiptURLs: [URL]
    /// Other apps the same installer put in place and that are still there.
    let otherApps: [String]
}

struct SystemExtensionInfo: Equatable, Sendable {
    let bundleID: String
    let teamID: String
    let name: String
    let active: Bool
}

enum SystemExtensionScanner {

    static func installed(in env: AppEnvironment) -> [SystemExtensionInfo] {
        let result = env.runner.run(
            executable: env.runtimeTools.systemextensionsctl,
            arguments: ["list"],
            timeout: 20
        )
        guard !result.stdout.isEmpty else { return [] }
        return parse(result.stdout)
    }

    static func parse(_ output: String) -> [SystemExtensionInfo] {
        var result: [SystemExtensionInfo] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let text = String(line)
            let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 4 else { continue }
            guard tokens[0] == "*" || tokens[0] == "-", tokens[1] == "*" || tokens[1] == "-" else { continue }
            let team = tokens[2] == "-" ? "" : tokens[2]
            let bundleID = tokens[3]
            guard bundleID.contains(".") else { continue }
            let active = text.contains("[activated enabled]")
                || (tokens[0] == "*" && tokens[1] == "*" && text.lowercased().contains("activated"))
            let name = tokens.count >= 5 ? tokens[4] : bundleID
            result.append(SystemExtensionInfo(
                bundleID: bundleID,
                teamID: team,
                name: name,
                active: active
            ))
        }
        return result
    }
}

struct AppEvidence: Equatable {
    let appURL: URL
    let bundleID: String
    let name: String
    let version: String
    let nestedBundleIDs: [String]
    let appGroups: [String]
    let teamID: String?
    let executableName: String?
    let productNames: [String]
    let crProductDirName: String?
    let claimedNames: Set<String>
    let launchJobs: [LaunchJob]
    let receipts: [PackageReceipt]
    let systemExtensions: [SystemExtensionInfo]

    var allBundleIDs: [String] {
        var ids = [bundleID]
        ids.append(contentsOf: nestedBundleIDs)
        return ids
    }

    /// An app without a real id is known by its file name; that is a name, not an id.
    func matchesBundleID(_ candidate: String) -> Bool {
        let lower = candidate.lowercased()
        return lower.contains(".") && allBundleIDs.contains { $0.lowercased() == lower }
    }

    func matchesBundleIDPrefix(_ candidate: String) -> Bool {
        let lower = candidate.lowercased()
        return allBundleIDs.contains { id in
            let current = id.lowercased()
            return current.count >= 4 && lower.hasPrefix(current + ".")
        }
    }

    func matchesAppGroup(_ candidate: String) -> Bool {
        let lower = candidate.lowercased()
        return appGroups.contains { $0.lowercased() == lower }
    }
}

struct BundleEvidenceCollector {
    let env: AppEnvironment

    func collect(app: AppInfo, includeReceipts: Bool = true, includeExtensions: Bool = true) -> AppEvidence {
        let meta = BundleMetadataReader.read(at: app.url)
        let bundleID = meta?.bundleID ?? app.bundleID
        let names = meta?.claimedNames ?? Set([app.name.lowercased()]).filter { $0.count >= 3 }
        let nested = BundleMetadataReader.nestedBundleIDs(in: app.url, primary: bundleID)
        let groups = entitlementsAppGroups(at: app.url)
        let team = teamIdentifier(at: app.url)
        let jobs = LaunchdScanner.jobs(in: env)

        let allIDs = Set(([bundleID] + nested).map { $0.lowercased() })
        let provenJobs = jobs.filter { job in
            if LaunchdScanner.programIsInsideBundle(job.program, bundleURL: app.url) { return true }
            return allIDs.contains(job.label.lowercased())
        }

        let receipts = includeReceipts ? receipts(for: bundleID, nested: nested, appURL: app.url) : []
        let extensions = includeExtensions ? SystemExtensionScanner.installed(in: env) : []

        let productNames = Array(Set([meta?.name, meta?.displayName].compactMap { $0 })).sorted()
        return AppEvidence(
            appURL: app.url,
            bundleID: bundleID,
            name: meta?.displayName ?? app.name,
            version: meta?.version ?? app.version,
            nestedBundleIDs: nested,
            appGroups: groups,
            teamID: team,
            executableName: meta?.executableName,
            productNames: productNames,
            crProductDirName: meta?.crProductDirName,
            claimedNames: names,
            launchJobs: provenJobs,
            receipts: receipts,
            systemExtensions: extensions
        )
    }

    func entitlementsAppGroups(at appURL: URL) -> [String] {
        env.appGroups.groups(of: appURL) { readAppGroups(at: appURL) } ?? []
    }

    /// Nil when the signature could not be read; that says nothing about what the app shares.
    private func readAppGroups(at appURL: URL) -> [String]? {
        let result = env.runner.run(
            executable: env.runtimeTools.codesign,
            arguments: ["-d", "--entitlements", "-", "--xml", appURL.path],
            timeout: 20
        )
        guard result.succeeded else { return nil }
        guard let data = result.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let groups = dictionary["com.apple.security.application-groups"] as? [String]
        else { return [] }
        return groups.filter { !$0.isEmpty }
    }

    func teamIdentifier(at appURL: URL) -> String? {
        let result = env.runner.run(
            executable: env.runtimeTools.codesign,
            arguments: ["-dvv", appURL.path],
            timeout: 20
        )
        let combined = result.stdout + "\n" + result.stderr
        for line in combined.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("TeamIdentifier=") else { continue }
            let value = String(text.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.lowercased() == "not set" { return nil }
            return value
        }
        return nil
    }

    // MARK: - Receipts

    private func receiptFilesByID() -> [String: [URL]] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: env.receipts.path) else { return [:] }
        var map: [String: [URL]] = [:]
        for name in names {
            let lower = name.lowercased()
            let packageID: String
            if lower.hasSuffix(".bom") {
                packageID = String(name.dropLast(4))
            } else if lower.hasSuffix(".plist") {
                packageID = String(name.dropLast(6))
            } else {
                continue
            }
            map[packageID, default: []].append(env.receipts.appendingPathComponent(name))
        }
        return map
    }

    /// True when the installer record `id` lists an app that is in none of the Applications folders any more. A record without
    /// an app belongs to a command line tool, which may well be here.
    func recordsAGoneApp(_ id: String) -> Bool {
        guard let packageID = receiptFilesByID().keys.first(where: { $0.lowercased() == id.lowercased() }) else { return false }
        let listed = env.runner.run(executable: env.runtimeTools.pkgutil, arguments: ["--files", packageID], timeout: 20)
        guard listed.succeeded else { return false }
        let apps = Set(listed.stdout.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let parts = line.split(separator: "/")
            guard let end = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
            return parts[(parts.first == "Applications" ? 1 : 0)...end].joined(separator: "/")
        })
        return !apps.isEmpty && !apps.contains { app in
            let name = (app as NSString).lastPathComponent
            return FileIdentity(path: "/" + app) != nil || env.applications.contains { folder in
                [app, name].contains { FileIdentity(path: folder.appendingPathComponent($0).path) != nil }
            }
        }
    }

    private func receipts(for bundleID: String, nested: [String], appURL: URL) -> [PackageReceipt] {
        let filesByID = receiptFilesByID()
        guard !filesByID.isEmpty else { return [] }
        let lowerID = bundleID.lowercased()
        let nestedLower = Set(nested.map { $0.lowercased() })
        let appBundleName = appURL.lastPathComponent.lowercased()
        let nameKey = appURL.deletingPathExtension().lastPathComponent.lowercased()

        var receipts: [PackageReceipt] = []
        for (packageID, receiptURLs) in filesByID.sorted(by: { $0.key < $1.key }) {
            let lowerPackage = packageID.lowercased()
            let isDirectID = lowerPackage == lowerID || nestedLower.contains(lowerPackage)
            let looksRelated = isDirectID
                || (lowerID.count >= 4 && lowerPackage.contains(lowerID))
                || (nameKey.count >= 4 && lowerPackage.contains(nameKey))
            guard looksRelated else { continue }

            let listed = env.runner.run(
                executable: env.runtimeTools.pkgutil, arguments: ["--files", packageID], timeout: 20)
            let files = listed.succeeded ? listed.stdout.split(whereSeparator: \.isNewline).map { $0.lowercased() } : []
            let apps = Set(files.compactMap { file in
                file.split(separator: "/").first { $0.hasSuffix(".app") }.map(String.init)
            })
            // A record named exactly like the app counts even when its list of files cannot be read.
            guard apps.contains(appBundleName) || isDirectID else { continue }
            let others = apps.subtracting([appBundleName]).filter { name in
                env.applications.contains { FileIdentity(path: $0.appendingPathComponent(name).path) != nil }
            }
            receipts.append(PackageReceipt(packageID: packageID, receiptURLs: receiptURLs, otherApps: others.sorted()))
        }
        return receipts
    }
}

/// The claims of one installed app, used to decide whether a name belongs to
/// another app too. Built from Info.plist only, except for app groups which are
/// queried lazily only when the target app actually has group containers.
struct InstalledAppSummary: Equatable {
    let url: URL
    let bundleID: String
    let name: String
    let claimedNames: Set<String>
    var appGroups: Set<String> = []
    var nestedIDs: [String] = []
}

enum InstalledAppSummaryBuilder {

    static func summaries(for apps: [AppInfo]) -> [InstalledAppSummary] {
        apps.compactMap { app in
            guard let meta = BundleMetadataReader.read(at: app.url) else { return nil }
            return InstalledAppSummary(
                url: app.url,
                bundleID: meta.bundleID,
                name: meta.displayName,
                claimedNames: meta.claimedNames
            )
        }
    }

    /// Adds what the target may share with others: app groups of every app, and the parts inside apps of the same maker.
    static func withSharedParts(
        _ summaries: [InstalledAppSummary], target: AppEvidence, env: AppEnvironment
    ) -> [InstalledAppSummary] {
        let own = target.bundleID.lowercased() + "."
        let hasForeignParts = target.nestedBundleIDs.contains { !$0.lowercased().hasPrefix(own) }
        let vendor = vendorPrefix(target.bundleID)
        let collector = BundleEvidenceCollector(env: env)
        return summaries.map { summary in
            var summary = summary
            if !target.appGroups.isEmpty {
                summary.appGroups = Set(collector.entitlementsAppGroups(at: summary.url).map { $0.lowercased() })
            }
            if hasForeignParts, vendor != nil, vendorPrefix(summary.bundleID) == vendor {
                summary.nestedIDs = BundleMetadataReader.nestedBundleIDs(in: summary.url, primary: summary.bundleID)
            }
            return summary
        }
    }

    /// `com.docker` of `com.docker.docker`. Behind a code host the account counts too: `com.github.someone`.
    static func vendorPrefix(_ bundleID: String) -> String? {
        let parts = bundleID.lowercased().split(separator: ".")
        let hosts: Set<String> = ["com.github", "io.github", "com.gitlab", "com.electron", "net.sourceforge", "com.googlecode"]
        let length = hosts.contains(parts.prefix(2).joined(separator: ".")) ? 3 : 2
        guard parts.count >= 3 else { return nil }
        return parts.prefix(length).joined(separator: ".")
    }
}

/// The app groups of each installed app. Reading them starts a process, so each version of an app is asked once.
final class AppGroupCache: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [String: [String]] = [:]

    func groups(of app: URL, read: () -> [String]?) -> [String]? {
        let info = app.appendingPathComponent("Contents/Info.plist").path
        let key = "\(app.path)|\(FileIdentity(path: info)?.inode ?? 0)"
        lock.lock()
        let cached = known[key]
        lock.unlock()
        if let cached { return cached }
        guard let groups = read() else { return nil }
        lock.lock()
        known[key] = groups
        lock.unlock()
        return groups
    }
}
