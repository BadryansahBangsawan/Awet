import Darwin
import Foundation
import AwetCore

struct AppUpdateOffer: Equatable, Sendable {
    let appID: String
    let app: AppInfo
    let newVersion: String
    let fromAppStore: Bool
    let enclosureURL: URL?
}

struct AppcastItem: Equatable {
    /// What people read, such as 2.1. Nil when the feed only has a build number.
    var shortVersion: String?
    var build: String?
    var enclosureURL: URL?
    var minimumSystem: String?
    /// Betas and other channels are for people who asked for them inside the app.
    var channel: String?

    var version: String { shortVersion ?? build ?? "" }
}

enum VersionOrder {
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = normalize(candidate)
        let rhs = normalize(current)
        if lhs.isEmpty { return false }
        if rhs.isEmpty { return true }
        let leftParts = lhs.split(separator: ".")
        let rightParts = rhs.split(separator: ".")
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let left = index < leftParts.count ? String(leftParts[index]) : "0"
            let right = index < rightParts.count ? String(rightParts[index]) : "0"
            let comparison = compareComponent(left, right)
            if comparison != .orderedSame { return comparison == .orderedDescending }
        }
        return false
    }

    static func normalize(_ value: String) -> String {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") { trimmed.removeFirst() }
        return trimmed
    }

    private static func compareComponent(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if let a = Int(lhs), let b = Int(rhs) {
            return a == b ? .orderedSame : (a > b ? .orderedDescending : .orderedAscending)
        }
        return lhs.compare(rhs, options: [.numeric, .caseInsensitive])
    }
}

final class AppcastParser: NSObject, XMLParserDelegate {
    private var items: [AppcastItem] = []
    private var item: AppcastItem?
    private var isInDeltas = false
    private var text = ""

    static func parse(_ data: Data) -> [AppcastItem] {
        let parser = AppcastParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return parser.items.filter { !$0.version.isEmpty }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {
        text = ""
        switch (qName ?? elementName).lowercased() {
        case "item": item = AppcastItem()
        case "sparkle:deltas": isInDeltas = true
        case "enclosure" where !isInDeltas:
            let system = attributes["sparkle:os"] ?? "macos"
            guard item?.enclosureURL == nil, system == "macos" || system == "osx" else { return }
            item?.enclosureURL = attributes["url"].flatMap(URL.init(string:))
            if let version = attributes["sparkle:version"] { item?.build = version }
            if let version = attributes["sparkle:shortVersionString"] { item?.shortVersion = version }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(data: block, encoding: .utf8) ?? "" }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        switch (qName ?? elementName).lowercased() {
        case "item":
            if let item { items.append(item) }
            item = nil
        case "sparkle:deltas": isInDeltas = false
        case "sparkle:version" where !value.isEmpty: item?.build = value
        case "sparkle:shortversionstring" where !value.isEmpty: item?.shortVersion = value
        case "sparkle:minimumsystemversion" where !value.isEmpty: item?.minimumSystem = value
        case "sparkle:channel" where !value.isEmpty: item?.channel = value
        default: break
        }
    }
}

enum SystemVersion {
    static func meets(_ minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else { return true }
        let now = ProcessInfo.processInfo.operatingSystemVersion
        return !VersionOrder.isNewer(minimum, than: "\(now.majorVersion).\(now.minorVersion).\(now.patchVersion)")
    }
}

struct UpdateChecker {
    enum Answer {
        case offer(AppUpdateOffer)
        /// Up to date, or its maker says nothing about updates in a way Awet can read.
        case nothing
        /// Nobody could be asked, which says nothing about the app.
        case offline
        case notAsked
    }

    let env: AppEnvironment

    func check(app: AppInfo) async -> Answer {
        do {
            return try await find(app)
        } catch let error as URLError where Self.offline.contains(error.code) {
            return .offline
        } catch {
            return .nothing
        }
    }

    private static let offline: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
    ]

    private func find(_ app: AppInfo) async throws -> Answer {
        let meta = BundleMetadataReader.read(at: app.url)
        let info = BundleMetadataReader.infoPlist(at: app.url) ?? [:]
        let installedVersion = meta?.version ?? app.version
        let receiptPath = app.url.appendingPathComponent("Contents/_MASReceipt").path
        let isAppStore = FileManager.default.fileExists(atPath: receiptPath)

        if isAppStore {
            if let version = try await appStoreVersion(bundleID: meta?.bundleID ?? app.bundleID),
               VersionOrder.isNewer(version, than: installedVersion) {
                return .offer(AppUpdateOffer(
                    appID: app.id,
                    app: app,
                    newVersion: version,
                    fromAppStore: true,
                    enclosureURL: nil
                ))
            }
            return .nothing
        }

        guard let feedString = info["SUFeedURL"] as? String, let feedURL = URL(string: feedString) else { return .notAsked }
        if let item = try await latestAppcastItem(feedURL: feedURL),
           item.shortVersion.map({ VersionOrder.isNewer($0, than: installedVersion) })
               ?? VersionOrder.isNewer(item.version, than: info["CFBundleVersion"] as? String ?? installedVersion) {
            return .offer(AppUpdateOffer(
                appID: app.id,
                app: app,
                newVersion: item.version,
                fromAppStore: false,
                enclosureURL: item.enclosureURL
            ))
        }
        return .nothing
    }

    private func appStoreVersion(bundleID: String) async throws -> String? {
        guard var components = URLComponents(string: "https://itunes.apple.com/lookup") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: "us"),
        ]
        guard let url = components.url else { return nil }
        let data = try await env.http.data(from: url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let version = first["version"] as? String,
              !version.isEmpty
        else { return nil }
        return version
    }

    private func latestAppcastItem(feedURL: URL) async throws -> AppcastItem? {
        let data = try await env.http.data(from: feedURL)
        let items = AppcastParser.parse(data).filter {
            $0.channel == nil && $0.enclosureURL != nil && SystemVersion.meets($0.minimumSystem)
        }
        return items.max { left, right in VersionOrder.isNewer(right.version, than: left.version) }
    }
}

enum UpdateInstallError: LocalizedError, Equatable {
    case appStoreOnly
    case missingDownloadURL
    case missingInstalledSignature
    case stillOpen
    case downloadFailed
    case unsupportedArtifact
    case extractionFailed
    case signatureInvalid
    case wrongApp
    case needsNewerSystem
    case replaceFailed
    /// The old version could not go back to its place and is at this path.
    case oldVersionMoved(String)

    var errorDescription: String? {
        switch self {
        case .appStoreOnly: t("Update app ini lewat App Store, ya.")
        case .missingDownloadURL: t("Pembuatnya nggak ngasih link unduhan.")
        case .missingInstalledSignature: t("Pembuat app yang sekarang nggak kebaca, jadi update-nya nggak bisa dicek.")
        case .stillOpen: t("App-nya masih kebuka. Tutup dulu, terus coba lagi.")
        case .downloadFailed: t("Unduhannya gagal. Cek internet kamu, terus coba lagi.")
        case .unsupportedArtifact: t("Jenis file update-nya belum bisa dipasang Awet. Update dari app-nya langsung, ya.")
        case .extractionFailed: t("File update-nya nggak bisa dibuka.")
        case .signatureInvalid: t("Update-nya bukan dari pembuat yang sama, jadi nggak dipasang.")
        case .wrongApp: t("Isi unduhannya bukan versi baru app ini, jadi nggak dipasang.")
        case .needsNewerSystem: t("Versi barunya butuh macOS yang lebih baru.")
        case .replaceFailed: t("App-nya nggak bisa diganti. Versi lamanya tetap aman.")
        case .oldVersionMoved(let path): t("Versi barunya nggak lolos cek, jadi jangan dibuka. Versi lamanya aman di %@", path)
        }
    }
}

/// Downloads, checks and swaps in a new version. The swap is one step for the disk: after a power cut there is either the
/// old app or the new one, never none.
struct UpdateInstaller {
    let env: AppEnvironment

    func install(app: AppInfo, offer: AppUpdateOffer, onInstalling: () async -> Void = {}) async -> Result<Void, UpdateInstallError> {
        do {
            try await run(app: app, offer: offer, onInstalling: onInstalling)
            return .success(())
        } catch {
            return .failure(error as? UpdateInstallError ?? .replaceFailed)
        }
    }

    private func run(app: AppInfo, offer: AppUpdateOffer, onInstalling: () async -> Void) async throws {
        if offer.fromAppStore { throw UpdateInstallError.appStoreOnly }
        guard let link = offer.enclosureURL else { throw UpdateInstallError.missingDownloadURL }
        let installed = app.url.standardizedFileURL
        guard let team = BundleEvidenceCollector(env: env).teamIdentifier(at: installed),
              team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { throw UpdateInstallError.missingInstalledSignature }
        try refuseWhenOpen(app)

        guard let download = try? await env.http.download(from: link) else { throw UpdateInstallError.downloadFailed }
        var temporary = download.path.contains("awet-update-") ? [download.deletingLastPathComponent()] : []
        defer { for folder in temporary { try? FileManager.default.removeItem(at: folder) } }
        await onInstalling()

        let prepared = try unpack(download, temporary: &temporary)
        // On the disk of the installed app, so that the swap needs no copying.
        guard let staging = try? FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        else { throw UpdateInstallError.replaceFailed }
        temporary.append(staging)
        let new = staging.appendingPathComponent(installed.lastPathComponent)
        try FileManager.default.moveItem(at: prepared, to: new)

        try checkSignature(of: new, team: team)
        try checkIsUpdate(new, of: installed)
        try refuseWhenOpen(app)
        try swap(new, installed)
        do {
            try checkSignature(of: installed, team: team)
        } catch {
            guard (try? swap(new, installed)) != nil else {
                // `new` is the old version now, in a folder that is about to be deleted.
                if let trashed = try? env.trash(new) { throw UpdateInstallError.oldVersionMoved(trashed.path) }
                temporary.removeAll { $0 == staging }
                throw UpdateInstallError.oldVersionMoved(new.path)
            }
            throw error
        }
    }

    private func refuseWhenOpen(_ app: AppInfo) throws {
        if env.isRunning(app.bundleID, app.url) { throw UpdateInstallError.stillOpen }
    }

    private func swap(_ one: URL, _ other: URL) throws {
        guard renamex_np(one.path, other.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateInstallError.replaceFailed }
    }

    /// The same maker signs several apps, and an old version of this one is signed just as well.
    private func checkIsUpdate(_ new: URL, of installed: URL) throws {
        guard let new = BundleMetadataReader.infoPlist(at: new), let old = BundleMetadataReader.infoPlist(at: installed),
              let id = new["CFBundleIdentifier"] as? String, id == old["CFBundleIdentifier"] as? String
        else { throw UpdateInstallError.wrongApp }
        func newer(_ key: String) -> Bool {
            VersionOrder.isNewer(new[key] as? String ?? "", than: old[key] as? String ?? "")
        }
        func older(_ key: String) -> Bool {
            VersionOrder.isNewer(old[key] as? String ?? "", than: new[key] as? String ?? "")
        }
        let short = "CFBundleShortVersionString"
        guard newer(short) || (!older(short) && newer("CFBundleVersion")) else { throw UpdateInstallError.wrongApp }
        guard SystemVersion.meets(new["LSMinimumSystemVersion"] as? String) else { throw UpdateInstallError.needsNewerSystem }
    }

    private func unpack(_ download: URL, temporary: inout [URL]) throws -> URL {
        switch download.pathExtension.lowercased() {
        case "app":
            return download
        case "zip":
            let folder = try temporaryFolder("awet-unzip-", &temporary)
            guard run(env.runtimeTools.ditto, ["-x", "-k", download.path, folder.path], 300), let app = findApp(in: folder)
            else { throw UpdateInstallError.extractionFailed }
            return app
        case "dmg":
            let mount = try temporaryFolder("awet-mount-", &temporary)
            let folder = try temporaryFolder("awet-dmg-", &temporary)
            guard run(env.runtimeTools.hdiutil, ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, download.path], 120)
            else { throw UpdateInstallError.extractionFailed }
            defer { _ = run(env.runtimeTools.hdiutil, ["detach", mount.path], 60) }
            guard let app = findApp(in: mount) else { throw UpdateInstallError.extractionFailed }
            let copy = folder.appendingPathComponent(app.lastPathComponent)
            guard (try? FileManager.default.copyItem(at: app, to: copy)) != nil else { throw UpdateInstallError.extractionFailed }
            return copy
        default:
            throw UpdateInstallError.unsupportedArtifact
        }
    }

    private func run(_ tool: String, _ arguments: [String], _ timeout: TimeInterval) -> Bool {
        env.runner.run(executable: tool, arguments: arguments, timeout: timeout).succeeded
    }

    /// Anyone can write a team id into a signature of their own; only a certificate from Apple proves it.
    private func checkSignature(of app: URL, team: String) throws {
        let requirement = "-R=anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard run(env.runtimeTools.codesign, ["--verify", "--deep", "--strict", requirement, app.path], 300)
        else { throw UpdateInstallError.signatureInvalid }
    }

    private func findApp(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return nil }
        var found: [URL] = []
        for case let url as URL in enumerator {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if url.pathExtension.lowercased() == "app" {
                if isFolder { found.append(url) }
                enumerator.skipDescendants()
            } else if enumerator.level >= 4 {
                enumerator.skipDescendants()
            }
        }
        return found.min { $0.path < $1.path }
    }

    private func temporaryFolder(_ prefix: String, _ temporary: inout [URL]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporary.append(url)
        return url
    }
}
