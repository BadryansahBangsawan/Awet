import Foundation
import AwetCore

struct AppUpdateOffer: Equatable, Sendable {
    let appID: String
    let app: AppInfo
    let newVersion: String
    let fromAppStore: Bool
    let enclosureURL: URL?
    let installedTeamID: String?
}

struct AppcastItem: Equatable {
    let version: String
    let enclosureURL: URL?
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
    private var insideItem = false
    private var versionElement = ""
    private var enclosureVersion = ""
    private var shortVersion = ""
    private var enclosureURLString = ""
    private var currentText = ""
    private var captureTag = ""

    static func parse(_ data: Data) -> [AppcastItem] {
        let parser = AppcastParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return parser.items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = (qName ?? elementName).lowercased()
        if tag == "item" {
            insideItem = true
            versionElement = ""
            enclosureVersion = ""
            shortVersion = ""
            enclosureURLString = ""
            currentText = ""
            captureTag = ""
            return
        }
        guard insideItem else { return }
        if tag == "enclosure" {
            for (key, value) in attributeDict {
                let lowerKey = key.lowercased()
                if lowerKey == "url" { enclosureURLString = value }
                if lowerKey.hasSuffix("shortversionstring") { shortVersion = value }
                if lowerKey == "version" || lowerKey.hasSuffix(":version") || lowerKey.hasSuffix("version") {
                    if lowerKey != "url" { enclosureVersion = value }
                }
            }
            return
        }
        if tag.hasSuffix("shortversionstring") || tag == "version" || tag.hasSuffix(":version") {
            captureTag = tag
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem, !captureTag.isEmpty else { return }
        currentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideItem, !captureTag.isEmpty, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        currentText += text
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = (qName ?? elementName).lowercased()
        if tag == "item" {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen = firstNonEmpty([shortVersion, tagValue(tag: captureTag, text: trimmed), enclosureVersion])
            if !chosen.isEmpty {
                items.append(AppcastItem(
                    version: chosen,
                    enclosureURL: URL(string: enclosureURLString)
                ))
            }
            insideItem = false
            captureTag = ""
            currentText = ""
            return
        }
        if tag == captureTag {
            currentText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            // The text stays available for didEndElement("item"); for a
            // standalone sparkle:shortVersionString element store it now.
            if tag.hasSuffix("shortversionstring") {
                shortVersion = currentText
            } else if versionElement.isEmpty {
                versionElement = currentText
            }
            captureTag = ""
        }
    }

    private func tagValue(tag: String, text: String) -> String {
        if tag.hasSuffix("shortversionstring") { return shortVersion.isEmpty ? text : shortVersion }
        return versionElement.isEmpty ? text : versionElement
    }

    private func firstNonEmpty(_ values: [String]) -> String {
        for value in values where !value.isEmpty { return value }
        return ""
    }
}

struct UpdateChecker {
    let env: AppEnvironment

    func check(app: AppInfo) async -> AppUpdateOffer? {
        let meta = BundleMetadataReader.read(at: app.url)
        let info = BundleMetadataReader.infoPlist(at: app.url) ?? [:]
        let installedVersion = meta?.version ?? app.version
        let teamID = BundleEvidenceCollector(env: env).teamIdentifier(at: app.url)
        let receiptPath = app.url.appendingPathComponent("Contents/_MASReceipt").path
        let isAppStore = FileManager.default.fileExists(atPath: receiptPath)

        if isAppStore {
            if let version = await appStoreVersion(bundleID: meta?.bundleID ?? app.bundleID),
               VersionOrder.isNewer(version, than: installedVersion) {
                return AppUpdateOffer(
                    appID: app.id,
                    app: app,
                    newVersion: version,
                    fromAppStore: true,
                    enclosureURL: nil,
                    installedTeamID: teamID
                )
            }
            return nil
        }

        if let feedString = info["SUFeedURL"] as? String,
           let feedURL = URL(string: feedString),
           let item = await latestAppcastItem(feedURL: feedURL),
           VersionOrder.isNewer(item.version, than: installedVersion) {
            return AppUpdateOffer(
                appID: app.id,
                app: app,
                newVersion: item.version,
                fromAppStore: false,
                enclosureURL: item.enclosureURL,
                installedTeamID: teamID
            )
        }
        return nil
    }

    private func appStoreVersion(bundleID: String) async -> String? {
        guard var components = URLComponents(string: "https://itunes.apple.com/lookup") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: "us"),
        ]
        guard let url = components.url, let data = try? await env.http.data(from: url) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let version = first["version"] as? String,
              !version.isEmpty
        else { return nil }
        return version
    }

    private func latestAppcastItem(feedURL: URL) async -> AppcastItem? {
        guard let data = try? await env.http.data(from: feedURL) else { return nil }
        let items = AppcastParser.parse(data)
        return items.max { left, right in VersionOrder.isNewer(right.version, than: left.version) }
    }
}

enum UpdateInstallError: LocalizedError, Equatable {
    case appStoreOnly
    case missingDownloadURL
    case missingInstalledSignature
    case downloadFailed(String)
    case unsupportedArtifact(String)
    case extractionFailed(String)
    case signatureInvalid(String)
    case teamMismatch(expected: String, got: String)
    case replaceFailed(String)

    var errorDescription: String? {
        switch self {
        case .appStoreOnly:
            return t("Perbarui aplikasi ini lewat App Store.")
        case .missingDownloadURL:
            return t("Update ini tidak punya tautan unduhan.")
        case .missingInstalledSignature:
            return t("Tanda tangan aplikasi terpasang tidak bisa dibaca.")
        case .downloadFailed(let detail):
            return t("Unduhan update gagal: %@", detail)
        case .unsupportedArtifact(let name):
            return t("Berkas update tidak didukung: %@", name)
        case .extractionFailed(let detail):
            return t("Update tidak bisa dibuka: %@", detail)
        case .signatureInvalid(let detail):
            return t("Tanda tangan update tidak valid: %@", detail)
        case .teamMismatch(let expected, let got):
            return t("Tim update (%@) berbeda dengan aplikasi terpasang (%@).", got, expected)
        case .replaceFailed(let detail):
            return t("Gagal mengganti aplikasi: %@", detail)
        }
    }
}

struct UpdateInstaller {
    let env: AppEnvironment

    func install(app: AppInfo, offer: AppUpdateOffer) async -> Result<Void, UpdateInstallError> {
        if offer.fromAppStore { return .failure(.appStoreOnly) }
        guard let enclosureURL = offer.enclosureURL else { return .failure(.missingDownloadURL) }
        let installedURL = app.url.standardizedFileURL
        let installedTeam: String
        if let existing = offer.installedTeamID, !existing.isEmpty {
            installedTeam = existing
        } else if let collected = BundleEvidenceCollector(env: env).teamIdentifier(at: installedURL), !collected.isEmpty {
            installedTeam = collected
        } else {
            return .failure(.missingInstalledSignature)
        }

        let downloadURL: URL
        do {
            downloadURL = try await env.http.download(from: enclosureURL)
        } catch {
            return .failure(.downloadFailed(error.localizedDescription))
        }
        var cleanupDirectories: [URL] = []
        if downloadURL.path.contains("awet-update-") {
            cleanupDirectories.append(downloadURL.deletingLastPathComponent())
        }
        defer {
            for directory in cleanupDirectories {
                try? FileManager.default.removeItem(at: directory)
            }
        }

        let prepared: URL
        switch prepareApp(from: downloadURL, cleanupDirectories: &cleanupDirectories) {
        case .success(let url): prepared = url
        case .failure(let error): return .failure(error)
        }

        // Verify the downloaded bundle before touching the installed one.
        switch verifySignature(of: prepared, expectedTeam: installedTeam) {
        case .success: break
        case .failure(let error): return .failure(error)
        }

        let backupURL = installedURL.deletingLastPathComponent()
            .appendingPathComponent(".\(installedURL.lastPathComponent).awet-backup-\(UUID().uuidString)")
        let fileManager = FileManager.default
        do {
            try fileManager.moveItem(at: installedURL, to: backupURL)
        } catch {
            return .failure(.replaceFailed(error.localizedDescription))
        }

        func restoreOld() {
            try? fileManager.removeItem(at: installedURL)
            try? fileManager.moveItem(at: backupURL, to: installedURL)
        }

        do {
            try fileManager.moveItem(at: prepared, to: installedURL)
        } catch {
            restoreOld()
            return .failure(.replaceFailed(error.localizedDescription))
        }

        // Verify the swapped bundle too: any failure restores the old one.
        switch verifySignature(of: installedURL, expectedTeam: installedTeam) {
        case .success:
            break
        case .failure(let error):
            restoreOld()
            return .failure(error)
        }

        do {
            try fileManager.removeItem(at: backupURL)
        } catch {
            restoreOld()
            return .failure(.replaceFailed(error.localizedDescription))
        }

        return .success(())
    }

    private func prepareApp(from downloadURL: URL, cleanupDirectories: inout [URL]) -> Result<URL, UpdateInstallError> {
        let ext = downloadURL.pathExtension.lowercased()
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: downloadURL.path, isDirectory: &isDirectory)
        if ext == "app", isDirectory.boolValue {
            return .success(downloadURL)
        }
        if ext == "zip" {
            let directory = uniqueTempDirectory(prefix: "awet-unzip-")
            cleanupDirectories.append(directory)
            let result = env.runner.run(
                executable: env.runtimeTools.ditto,
                arguments: ["-x", "-k", downloadURL.path, directory.path],
                timeout: 180
            )
            guard result.succeeded else {
                return .failure(.extractionFailed(result.stderr.isEmpty ? result.stdout : result.stderr))
            }
            guard let app = findAppBundle(in: directory) else {
                return .failure(.extractionFailed(t("App baru tidak ditemukan di unduhan.")))
            }
            return .success(app)
        }
        if ext == "dmg" {
            let mountPoint = uniqueTempDirectory(prefix: "awet-mount-")
            let extraction = uniqueTempDirectory(prefix: "awet-dmg-")
            cleanupDirectories.append(mountPoint)
            cleanupDirectories.append(extraction)
            let attach = env.runner.run(
                executable: env.runtimeTools.hdiutil,
                arguments: ["attach", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, downloadURL.path],
                timeout: 120
            )
            guard attach.succeeded else {
                return .failure(.extractionFailed(attach.stderr.isEmpty ? attach.stdout : attach.stderr))
            }
            defer {
                _ = env.runner.run(
                    executable: env.runtimeTools.hdiutil,
                    arguments: ["detach", mountPoint.path],
                    timeout: 60
                )
            }
            guard let mountedApp = findAppBundle(in: mountPoint) else {
                return .failure(.extractionFailed(t("App baru tidak ditemukan di disk image.")))
            }
            let destination = extraction.appendingPathComponent(mountedApp.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: mountedApp, to: destination)
            } catch {
                return .failure(.extractionFailed(error.localizedDescription))
            }
            return .success(destination)
        }
        return .failure(.unsupportedArtifact(downloadURL.lastPathComponent))
    }

    private func verifySignature(of appURL: URL, expectedTeam: String) -> Result<Void, UpdateInstallError> {
        let verify = env.runner.run(
            executable: env.runtimeTools.codesign,
            arguments: ["--verify", "--deep", "--strict", appURL.path],
            timeout: 60
        )
        guard verify.succeeded else {
            return .failure(.signatureInvalid(verify.stderr.isEmpty ? verify.stdout : verify.stderr))
        }
        let details = env.runner.run(
            executable: env.runtimeTools.codesign,
            arguments: ["-dvv", appURL.path],
            timeout: 20
        )
        let combined = details.stdout + "\n" + details.stderr
        var team: String?
        for line in combined.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("TeamIdentifier=") {
                team = String(text.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard let team, !team.isEmpty, team.lowercased() != "not set" else {
            return .failure(.signatureInvalid(t("Tim pembuat tidak ditemukan.")))
        }
        guard team.caseInsensitiveCompare(expectedTeam) == .orderedSame else {
            return .failure(.teamMismatch(expected: expectedTeam, got: team))
        }
        return .success(())
    }

    private func findAppBundle(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        var found: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            if url.pathExtension.lowercased() == "app" {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir { found.append(url) }
                enumerator.skipDescendants()
            } else if enumerator.level >= 4 {
                enumerator.skipDescendants()
            }
        }
        return found.sorted { $0.path < $1.path }.first
    }

    private func uniqueTempDirectory(prefix: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
