import Foundation
import AwetCore

/// Finds leftovers whose owner app is no longer installed, using the same
/// evidence rules as uninstall: bundle-id-shaped names, container metadata,
/// launchd labels and system extension identifiers. Anything an installed app
/// claims, and every Apple item, is never offered.
struct OrphanScanner {
    let env: AppEnvironment

    private struct Candidate {
        let identifier: String
        let url: URL
        let kind: LeftoverKind
        let layer: RootLayer
        let proof: String
        let bytes: Int64?
        let isDirectory: Bool
    }

    func scan(installedSummaries: [InstalledAppSummary]) async -> [OrphanGroup] {
        var candidates: [Candidate] = []
        var seen: Set<String> = []

        func addCandidate(
            identifier: String,
            url: URL,
            kind: LeftoverKind,
            layer: RootLayer,
            proof: String,
            bytes: Int64? = nil,
            isDirectory: Bool = false
        ) {
            let cleaned = cleanIdentifier(identifier)
            guard isIdentifierLike(cleaned), !isAppleIdentifier(cleaned) else { return }
            guard !isOwned(cleaned, by: installedSummaries) else { return }
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return }
            candidates.append(Candidate(
                identifier: cleaned,
                url: url.standardizedFileURL,
                kind: kind,
                layer: layer,
                proof: proof,
                bytes: bytes,
                isDirectory: isDirectory
            ))
        }

        // Simple directories: one level.
        let simpleRoots: [(URL, LeftoverKind, RootLayer)] = [
            (env.userLibrary.appendingPathComponent("Caches", isDirectory: true), .cache, .surface),
            (env.userLibrary.appendingPathComponent("Logs", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("WebKit", isDirectory: true), .cache, .deep),
            (env.userLibrary.appendingPathComponent("Saved Application State", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Preferences", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Containers", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Group Containers", isDirectory: true), .settings, .deep),
            (env.userLibrary.appendingPathComponent("Application Scripts", isDirectory: true), .settings, .deep),
            (env.systemLibrary.appendingPathComponent("Caches", isDirectory: true), .cache, .surface),
            (env.systemLibrary.appendingPathComponent("Logs", isDirectory: true), .cache, .deep),
            (env.systemLibrary.appendingPathComponent("Preferences", isDirectory: true), .settings, .deep),
            (env.systemLibrary.appendingPathComponent("Application Support", isDirectory: true), .settings, .deep),
            (env.systemLibrary.appendingPathComponent("PrivilegedHelperTools", isDirectory: true), .background, .root),
            (env.darwinCache, .cache, .root),
            (env.darwinTemp, .cache, .root),
        ]
        for (directory, kind, layer) in simpleRoots {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            let isContainerDir = directory.lastPathComponent == "Containers"
                || directory.lastPathComponent == "Group Containers"
                || directory.lastPathComponent == "Application Scripts"
            for name in names.sorted() {
                let url = directory.appendingPathComponent(name)
                if name.hasPrefix(".") { continue }
                let identifier: String
                let proof: String
                if isContainerDir,
                   let metadata = UninstallSelection.containerMetadata(at: url),
                   let metaID = metadata.identifier, !metaID.isEmpty {
                    identifier = metaID
                    proof = "wadah metadata \(metaID) dan tidak ada app terpasang yang memilikinya"
                    if let creator = metadata.creator, isOwned(creator, by: installedSummaries) { continue }
                } else {
                    let derived = derivedIdentifier(from: name, directory: directory.lastPathComponent)
                    if derived.isEmpty { continue }
                    identifier = derived
                    proof = "nama \(name) milik \(derived) dan tidak ada app terpasang yang memilikinya"
                }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                addCandidate(
                    identifier: identifier,
                    url: url,
                    kind: kind,
                    layer: layer,
                    proof: proof,
                    isDirectory: isDir
                )
            }
        }

        // Application Support vendors, two levels deep.
        scanApplicationSupport(
            env.userLibrary.appendingPathComponent("Application Support", isDirectory: true),
            installedSummaries: installedSummaries,
            addCandidate: addCandidate
        )

        // Launch jobs whose program is gone or whose label belongs to no
        // installed app.
        for job in LaunchdScanner.jobs(in: env) {
            if jobOwnedByInstalledApp(job, installedSummaries: installedSummaries) { continue }
            let identifier = jobIdentifier(job)
            guard isIdentifierLike(identifier), !isAppleIdentifier(identifier) else { continue }
            let programExists = job.program.map { FileManager.default.fileExists(atPath: $0) } ?? false
            let proof: String
            if job.program != nil && !programExists {
                proof = "layanan latar \(job.label): program \(job.program ?? "") sudah tidak ada"
            } else {
                proof = "layanan latar \(job.label) tidak dimiliki app terpasang"
            }
            guard seen.insert(job.plistURL.standardizedFileURL.path).inserted else { continue }
            candidates.append(Candidate(
                identifier: identifier,
                url: job.plistURL.standardizedFileURL,
                kind: job.domain == .systemDaemon ? .background : .login,
                layer: .root,
                proof: proof,
                bytes: 0,
                isDirectory: false
            ))
        }

        // Active system extensions with no installed app claiming them.
        let extensions = SystemExtensionScanner.installed(in: env).filter(\.active)
        for extensionInfo in extensions {
            let identifier = extensionInfo.bundleID
            guard isIdentifierLike(identifier), !isAppleIdentifier(identifier) else { continue }
            guard !isOwned(identifier, by: installedSummaries) else { continue }
            let proof = "ekstensi sistem \(identifier) (tim \(extensionInfo.teamID)) aktif dan tidak ada app terpasang yang memilikinya"
            if seen.insert("extension:" + identifier.lowercased()).inserted {
                candidates.append(Candidate(
                    identifier: identifier,
                    url: URL(fileURLWithPath: "/System/Library/Extensions/\(identifier)"),
                    kind: .systemExtension,
                    layer: .root,
                    proof: proof,
                    bytes: 0,
                    isDirectory: false
                ))
            }
        }

        // Group into orphan groups by owner identifier.
        var groupsByID: [String: [Leftover]] = [:]
        var displayNames: [String: String] = [:]
        for candidate in candidates {
            let key = candidate.identifier.lowercased()
            let size = candidate.bytes ?? (candidate.isDirectory
                ? PrivateSize.total(of: candidate.url)
                : PrivateSize.total(of: candidate.url))
            let leftover = Leftover(
                id: candidate.url.path,
                kind: candidate.kind,
                layer: candidate.layer,
                paths: candidate.kind == .systemExtension ? [] : [candidate.url],
                bytes: size,
                count: 1,
                ownership: .proven(candidate.proof)
            )
            groupsByID[key, default: []].append(leftover)
            displayNames[key] = displayNames[key] ?? candidate.identifier
        }

        return groupsByID.map { key, leftovers in
            let sorted = leftovers.sorted(by: LeftoverOrder.isBefore)
            let identifier = displayNames[key] ?? key
            let isExtension = sorted.allSatisfy { $0.kind == .systemExtension }
            return OrphanGroup(
                id: "orphan:" + key,
                name: displayName(for: identifier),
                bundleID: identifier,
                leftovers: sorted,
                suggested: !isExtension
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func scanApplicationSupport(
        _ directory: URL,
        installedSummaries: [InstalledAppSummary],
        addCandidate: (String, URL, LeftoverKind, RootLayer, String, Int64?, Bool) -> Void
    ) {
        guard let vendors = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for vendor in vendors.sorted() where !vendor.hasPrefix(".") {
            let vendorURL = directory.appendingPathComponent(vendor)
            let vendorIsDir = (try? vendorURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let vendorID = cleanIdentifier(vendor)
            if isIdentifierLike(vendorID) {
                addCandidate(
                    vendorID, vendorURL, .settings, .deep,
                    "nama \(vendor) milik \(vendorID) dan tidak ada app terpasang yang memilikinya",
                    nil, vendorIsDir
                )
            }
            guard vendorIsDir,
                  let children = try? FileManager.default.contentsOfDirectory(atPath: vendorURL.path) else { continue }
            for child in children.sorted() where !child.hasPrefix(".") {
                let childURL = vendorURL.appendingPathComponent(child)
                let derived = cleanIdentifier(child)
                guard isIdentifierLike(derived), !isAppleIdentifier(derived) else { continue }
                guard !isOwned(derived, by: installedSummaries) else { continue }
                let isDir = (try? childURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                addCandidate(
                    derived, childURL, .settings, .deep,
                    "nama \(vendor)/\(child) milik \(derived) dan tidak ada app terpasang yang memilikinya",
                    nil, isDir
                )
            }
        }
    }

    // MARK: - Identifier and ownership rules

    private func derivedIdentifier(from name: String, directory: String) -> String {
        var stem = name
        let lower = name.lowercased()
        if lower.hasSuffix(".plist") {
            stem = String(name.dropLast(6))
        } else if lower.hasSuffix(".savedstate") {
            stem = String(name.dropLast(".savedState".count))
        } else if lower.hasSuffix(".binarycookies") {
            stem = String(name.dropLast(".binarycookies".count))
        } else if lower.hasSuffix(".bom") {
            stem = String(name.dropLast(4))
        }
        if directory == "ByHost" || lower.hasSuffix(".plist") {
            // ByHost is <id>.<UUID>; strip the UUID tail so it groups with the app.
            if let lastDot = stem.lastIndex(of: ".") {
                let tail = String(stem[stem.index(after: lastDot)...])
                if isUUID(tail) {
                    stem = String(stem[..<lastDot])
                }
            }
        }
        return stem
    }

    private func cleanIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isIdentifierLike(_ value: String) -> Bool {
        let lower = value.lowercased()
        guard !lower.isEmpty, !lower.hasPrefix("."), !lower.hasSuffix(".") else { return false }
        let parts = lower.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        for part in parts {
            guard !part.isEmpty else { return false }
            guard part.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return false }
        }
        return true
    }

    private func isAppleIdentifier(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.hasPrefix("com.apple.") || lower == "com.apple" { return true }
        if lower.hasPrefix("group.com.apple.") { return true }
        if lower.hasPrefix("apple.") || lower == "apple" { return true }
        if lower.contains(".apple.") && lower.hasPrefix("com.") { return true }
        return false
    }

    func isOwnedForRemoval(_ identifier: String, by summaries: [InstalledAppSummary]) -> Bool {
        isOwned(identifier, by: summaries)
    }

    private func isOwned(_ identifier: String, by summaries: [InstalledAppSummary]) -> Bool {
        let lower = identifier.lowercased()
        for summary in summaries {
            let bundleID = summary.bundleID.lowercased()
            if lower == bundleID || lower.hasPrefix(bundleID + ".") || lower.contains(bundleID) {
                return true
            }
            if summary.claimedNames.contains(lower) { return true }
            if summary.appGroups.contains(lower) { return true }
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
        if isIdentifierLike(job.label) { return job.label }
        if let program = job.program {
            let name = (program as NSString).lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            if isIdentifierLike(stem) { return stem }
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

    private func isUUID(_ value: String) -> Bool {
        let groups = value.split(separator: "-", omittingEmptySubsequences: false)
        let lengths = [8, 4, 4, 4, 12]
        guard groups.count == lengths.count else { return false }
        return zip(groups, lengths).allSatisfy { group, length in
            group.count == length && group.allSatisfy(\.isHexDigit)
        }
    }
}

/// Removes orphan leftovers after re-checking that no installed app claims
/// them. Paths move to the Trash; protected paths join one administrator prompt.
struct OrphanCleaner {
    let env: AppEnvironment

    func remove(_ groups: [OrphanGroup], installedSummaries: [InstalledAppSummary]) async -> CleanResult {
        let scanner = OrphanScanner(env: env)
        var result = CleanResult()
        var adminMoves: [AdminMove] = []
        var adminBytesByPath: [String: Int64] = [:]
        var adminOwnedPaths: Set<String> = []

        for group in groups {
            for leftover in group.leftovers {
                if leftover.kind == .systemExtension {
                    result.failures.append(CleanResult.Failure(
                        path: group.id,
                        reason: t("Ekstensi sistem tidak bisa dihapus dari sini.")
                    ))
                    continue
                }
                for path in leftover.paths {
                    if let refusal = PathGuard.refusal(for: path, env: env) {
                        result.failures.append(CleanResult.Failure(path: path.path, reason: refusal))
                        continue
                    }
                    if scanner.isOwnedForRemoval(path.lastPathComponent, by: installedSummaries)
                        || scanner.isOwnedForRemoval(path.deletingPathExtension().lastPathComponent, by: installedSummaries)
                        || scanner.isOwnedForRemoval(group.bundleID ?? "", by: installedSummaries) {
                        result.failures.append(CleanResult.Failure(
                            path: path.path,
                            reason: t("App terpasang masih memiliki item ini.")
                        ))
                        continue
                    }
                    let job: LaunchJob? = (leftover.kind == .login || leftover.kind == .background)
                        ? LaunchdScanner.parseJob(
                            at: path,
                            domain: LaunchJobStopper.domain(forPlist: path, env: env)
                        )
                        : nil
                    if env.requiresAdmin(path) {
                        guard let destination = TrashLocation.destination(for: path, env: env) else {
                            result.failures.append(CleanResult.Failure(
                                path: path.path,
                                reason: t("Gagal memindahkan ke Tempat Sampah.")
                            ))
                            continue
                        }
                        let key = path.standardizedFileURL.path
                        if adminOwnedPaths.insert(key).inserted {
                            let target: String? = job.map { item in
                                item.domain == .systemDaemon
                                    ? "system/\(item.label)"
                                    : LaunchJobStopper.userTarget(label: item.label, env: env)
                            }
                            adminMoves.append(AdminMove(source: path, destination: destination, bootoutTarget: target))
                            adminBytesByPath[key] = leftover.bytes
                        }
                        continue
                    }
                    if let job {
                        let target = LaunchJobStopper.userTarget(label: job.label, env: env)
                        if case .failed = LaunchJobStopper.stopIfLoaded(target: target, env: env) {
                            result.failures.append(CleanResult.Failure(
                                path: path.path,
                                reason: t("Layanan latar tidak bisa dihentikan.")
                            ))
                            continue
                        }
                    }
                    do {
                        if let destination = try env.trash(path) {
                            result.trashed[path] = destination
                        }
                        result.trashedBytes += leftover.bytes
                    } catch {
                        result.failures.append(CleanResult.Failure(
                            path: path.path,
                            reason: t("Gagal memindahkan ke Tempat Sampah.")
                        ))
                    }
                }
            }
        }

        if !adminMoves.isEmpty {
            let outcome = await AdminTrashExecutor(env: env).run(moves: adminMoves, receiptIDs: [])
            for move in adminMoves {
                if let destination = outcome.trashed[move.source] {
                    result.trashed[move.source] = destination
                    result.trashedBytes += adminBytesByPath[move.source.standardizedFileURL.path] ?? 0
                }
            }
            result.failures.append(contentsOf: outcome.failures)
        }

        return result
    }
}
