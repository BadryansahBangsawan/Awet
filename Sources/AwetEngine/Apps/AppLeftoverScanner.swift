import Foundation
import AwetCore

/// Scans the three layers for one app, using only evidence captured from its
/// bundle (bundle ids, app groups, team id, names, launch jobs, receipts,
/// extensions) plus name uniqueness against every other installed app.
struct AppLeftoverScanner {
    let env: AppEnvironment

    struct Context {
        let evidence: AppEvidence
        let otherSummaries: [InstalledAppSummary]
        let forgottenReceipts: Set<String>
        let includePermissions: Bool
        let refreshExtensions: Bool

        let otherBundleIDs: Set<String>
        let otherClaimsByName: [String: [String]]
        let otherClaimsByGroup: [String: [String]]

        init(
            evidence: AppEvidence,
            otherSummaries: [InstalledAppSummary],
            forgottenReceipts: Set<String> = [],
            includePermissions: Bool = true,
            refreshExtensions: Bool = false
        ) {
            self.evidence = evidence
            self.otherSummaries = otherSummaries
            self.forgottenReceipts = forgottenReceipts
            self.includePermissions = includePermissions
            self.refreshExtensions = refreshExtensions

            var bundleIDs: Set<String> = []
            var byName: [String: [String]] = [:]
            var byGroup: [String: [String]] = [:]
            for summary in otherSummaries {
                bundleIDs.insert(summary.bundleID.lowercased())
                for name in summary.claimedNames {
                    byName[name, default: []].append(summary.name)
                }
                for group in summary.appGroups {
                    byGroup[group.lowercased(), default: []].append(summary.name)
                }
            }
            self.otherBundleIDs = bundleIDs
            self.otherClaimsByName = byName
            self.otherClaimsByGroup = byGroup
        }
    }

    func scan(context: Context) -> [Leftover] {
        let evidence = context.evidence
        var leftovers: [Leftover] = []
        var seen: Set<String> = []

        func add(
            _ url: URL,
            kind: LeftoverKind,
            layer: RootLayer,
            ownership: Leftover.Ownership,
            bytes: Int64? = nil,
            count: Int = 1,
            id: String? = nil,
            isDirectory: Bool? = nil
        ) {
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { return }
            _ = isDirectory
            let size = bytes ?? (count == 1 ? PrivateSize.total(of: standardized) : 0)
            leftovers.append(Leftover(
                id: id ?? standardized.path,
                kind: kind,
                layer: layer,
                paths: [standardized],
                bytes: size,
                count: count,
                ownership: ownership
            ))
        }

        // The app bundle itself.
        if FileManager.default.fileExists(atPath: evidence.appURL.path) {
            add(
                evidence.appURL,
                kind: .app,
                layer: .surface,
                ownership: .proven("bundle aplikasi di \(evidence.appURL.path)"),
                isDirectory: true
            )
        }

        // Caches, logs, web storage: one level.
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Caches", isDirectory: true),
            context: context, kind: .cache, layer: .surface, category: .cache, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Logs", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .log, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .log, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .cache, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("WebKit", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .cache, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Saved Application State", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .savedState, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .byHost, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Preferences", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .preferences, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Application Scripts", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .applicationScripts, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Containers", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .container, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Group Containers", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .groupContainer, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Application Support/CrashReporter", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .cache, add: add)

        scanApplicationSupport(
            env.userLibrary.appendingPathComponent("Application Support", isDirectory: true),
            context: context, add: add)

        // System-wide user-visible places.
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("Application Support", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .applicationSupport, add: add)
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("Caches", isDirectory: true),
            context: context, kind: .cache, layer: .surface, category: .cache, add: add)
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("Logs", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .log, add: add)
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("Preferences", isDirectory: true),
            context: context, kind: .settings, layer: .deep, category: .preferences, add: add)
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("PrivilegedHelperTools", isDirectory: true),
            context: context, kind: .background, layer: .root, category: .helper, add: add)

        // /var/folders/<user>/C and T.
        scanSimpleDirectory(
            env.darwinCache, context: context, kind: .cache, layer: .root, category: .cache, add: add)
        scanSimpleDirectory(
            env.darwinTemp, context: context, kind: .cache, layer: .root, category: .cache, add: add)

        // Launchd jobs in the three domains.
        scanLaunchJobs(context: context, add: add)

        // Active system extensions.
        let extensions = activeExtensions(for: context)
        for extensionInfo in extensions {
            let proof = "ekstensi sistem \(extensionInfo.bundleID) (tim \(extensionInfo.teamID)) masih aktif"
            leftovers.append(Leftover(
                id: "systemExtension:\(extensionInfo.bundleID)",
                kind: .systemExtension,
                layer: .root,
                paths: [],
                bytes: 0,
                count: 1,
                ownership: .proven(proof)
            ))
        }

        // Receipts, normalised to package identifiers.
        if !evidence.receipts.isEmpty {
            for receipt in evidence.receipts where !context.forgottenReceipts.contains(receipt.packageID) {
                let proof = "receipt pkgutil \(receipt.packageID) memuat file di dalam bundle"
                leftovers.append(Leftover(
                    id: "receipt:\(receipt.packageID)",
                    kind: .receipt,
                    layer: .root,
                    paths: receipt.receiptURLs,
                    bytes: 0,
                    count: 1,
                    ownership: .proven(proof)
                ))
            }
        }

        if context.includePermissions, !evidence.bundleID.isEmpty {
            leftovers.append(Leftover(
                id: "permissions:\(evidence.bundleID)",
                kind: .permissions,
                layer: .root,
                paths: [],
                bytes: 0,
                count: 1,
                ownership: .proven("izin macOS (TCC) untuk \(evidence.bundleID)")
            ))
        }

        return leftovers.sorted(by: LeftoverOrder.isBefore)
    }

    // MARK: - Categories

    private enum Category {
        case cache, log, preferences, byHost, savedState, container, groupContainer
        case applicationScripts, applicationSupport, helper
    }

    private func scanSimpleDirectory(
        _ directory: URL,
        context: Context,
        kind: LeftoverKind,
        layer: RootLayer,
        category: Category,
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int, String?, Bool?) -> Void
    ) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names.sorted() {
            let url = directory.appendingPathComponent(name)
            let ownership = classify(
                url: url,
                name: name,
                relativePath: nil,
                category: category,
                context: context
            )
            guard let ownership else { continue }
            let actualKind: LeftoverKind
            if case .sharedWith = ownership, category == .groupContainer {
                actualKind = .shared
            } else if case .unclear = ownership {
                actualKind = .unclear
            } else if case .sharedWith = ownership, category == .groupContainer || category == .container {
                actualKind = .shared
            } else {
                actualKind = kind
            }
            add(url, actualKind, layer, ownership, nil, 1, nil, nil)
        }
    }

    private func scanApplicationSupport(
        _ directory: URL,
        context: Context,
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int, String?, Bool?) -> Void
    ) {
        guard let vendors = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for vendor in vendors.sorted() {
            let vendorURL = directory.appendingPathComponent(vendor)
            let isVendorDir = (try? vendorURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            var nestedMatches: [(URL, Leftover.Ownership, String)] = []
            if isVendorDir,
               let children = try? FileManager.default.contentsOfDirectory(atPath: vendorURL.path) {
                for child in children.sorted() {
                    let childURL = vendorURL.appendingPathComponent(child)
                    let relative = "\(vendor)/\(child)"
                    if let ownership = classify(
                        url: childURL,
                        name: child,
                        relativePath: relative,
                        category: .applicationSupport,
                        context: context
                    ) {
                        nestedMatches.append((childURL, ownership, relative))
                    }
                }
            }

            let directOwnership = classify(
                url: vendorURL,
                name: vendor,
                relativePath: nil,
                category: .applicationSupport,
                context: context
            )
            let directIsIdentifier = directOwnership.map { ownership in
                if case .proven(let proof) = ownership {
                    return proof.contains("bundle id") || proof.contains("metadata")
                }
                return false
            } ?? false
            if let directOwnership, nestedMatches.isEmpty || directIsIdentifier {
                let kind = kindFor(ownership: directOwnership, default: .settings, category: .applicationSupport)
                add(vendorURL, kind, .deep, directOwnership, nil, 1, nil, nil)
            }
            for (url, ownership, _) in nestedMatches {
                let kind = kindFor(ownership: ownership, default: .settings, category: .applicationSupport)
                add(url, kind, .deep, ownership, nil, 1, nil, nil)
            }
        }
    }

    private func kindFor(ownership: Leftover.Ownership, default fallback: LeftoverKind, category: Category) -> LeftoverKind {
        switch ownership {
        case .sharedWith:
            return category == .groupContainer ? .shared : .unclear
        case .unclear:
            return .unclear
        default:
            return fallback
        }
    }

    private func scanLaunchJobs(
        context: Context,
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int, String?, Bool?) -> Void
    ) {
        let evidence = context.evidence
        let jobs = LaunchdScanner.jobs(in: env)
        for job in jobs {
            var ownership: Leftover.Ownership?
            if LaunchdScanner.programIsInsideBundle(job.program, bundleURL: evidence.appURL) {
                ownership = .proven("launchd job \(job.label) menjalankan program di dalam bundle: \(job.program ?? "")")
            } else if evidence.matchesBundleID(job.label) {
                ownership = .proven("launchd job berlabel \(job.label) sama dengan bundle id")
            } else if let bundleID = matchingArgumentPrefix(job.label, evidence: evidence) {
                let suffix = String(job.label.dropFirst(bundleID.count + 1)).lowercased()
                if suffix == "helper" || suffix.hasPrefix("helper.")
                    || suffix == "shipit" || suffix.hasPrefix("shipit.") {
                    ownership = .proven("launchd job \(job.label) memakai nama helper bundle id")
                } else if suffix.hasPrefix("updater") || suffix.hasPrefix("agent") || suffix.hasPrefix("daemon") {
                    ownership = .proven("launchd job \(job.label) memakai label bundle id")
                } else {
                    ownership = .unclear
                }
            } else if let program = job.program,
                      !program.isEmpty,
                      let bundleID = matchingArgumentPrefix((program as NSString).lastPathComponent, evidence: evidence),
                      !bundleID.isEmpty {
                ownership = .proven("launchd job \(job.label) menjalankan helper \(program)")
            } else if let bundleID = matchingArgumentPrefix(job.plistURL.deletingPathExtension().lastPathComponent, evidence: evidence) {
                let suffix = job.plistURL.deletingPathExtension().lastPathComponent
                    .dropFirst(bundleID.count + 1).lowercased()
                if suffix == "helper" || suffix.hasPrefix("helper.") {
                    ownership = .proven("launch agent \(job.plistURL.lastPathComponent) memakai nama helper bundle id")
                } else if suffix.hasPrefix("updater") || suffix.hasPrefix("agent") || suffix.hasPrefix("daemon") {
                    ownership = .proven("launch agent \(job.plistURL.lastPathComponent) memakai nama bundle id")
                } else {
                    ownership = .unclear
                }
            }
            guard let ownership else { continue }
            let kind: LeftoverKind
            if case .unclear = ownership {
                kind = .unclear
            } else {
                kind = job.domain == .systemDaemon ? .background : .login
            }
            add(job.plistURL, kind, .root, ownership, 0, 1, nil, false)
        }
    }

    private func matchingArgumentPrefix(_ value: String, evidence: AppEvidence) -> String? {
        let lower = value.lowercased()
        for id in evidence.allBundleIDs.sorted(by: { $0.count > $1.count }) {
            let lowerID = id.lowercased()
            if lower == lowerID { return id }
            if lower.hasPrefix(lowerID + ".") { return id }
        }
        return nil
    }

    // MARK: - Classification

    private func classify(
        url: URL,
        name: String,
        relativePath: String?,
        category: Category,
        context: Context
    ) -> Leftover.Ownership? {
        let evidence = context.evidence

        // Container-style metadata is proof regardless of the folder name.
        if category == .container || category == .groupContainer || category == .applicationScripts {
            if let metadata = UninstallSelection.containerMetadata(at: url),
               let identifier = metadata.identifier, !identifier.isEmpty {
                if let ownership = containerIdentifierOwnership(identifier, context: context) {
                    return ownership
                }
                if category == .groupContainer,
                   !evidence.matchesAppGroup(identifier),
                   !evidence.matchesBundleID(identifier) {
                    // Belongs to someone else, or is an unknown shared group.
                    return nil
                }
            }
        }
        if category == .applicationScripts, let metadata = UninstallSelection.containerMetadata(at: url),
           let identifier = metadata.identifier {
            if let ownership = containerIdentifierOwnership(identifier, context: context) {
                return ownership
            }
        }

        switch category {
        case .preferences, .byHost:
            return preferencesOwnership(name: name, relativePath: relativePath, context: context)
        case .savedState:
            return savedStateOwnership(name: name, context: context)
        case .container:
            return containerOwnership(name: name, url: url, context: context)
        case .groupContainer:
            return groupOwnership(name: name, url: url, context: context)
        case .applicationScripts:
            if let direct = identifierOwnership(name: name, context: context) { return direct }
            if let metadata = UninstallSelection.containerMetadata(at: url),
               let identifier = metadata.identifier,
               let ownership = containerIdentifierOwnership(identifier, context: context) {
                return ownership
            }
            return nil
        case .applicationSupport:
            return applicationSupportOwnership(
                name: name,
                relativePath: relativePath,
                context: context
            )
        case .helper:
            return helperOwnership(name: name, url: url, context: context)
        case .cache, .log:
            return genericOwnership(name: name, context: context)
        }
    }

    private func containerIdentifierOwnership(
        _ identifier: String,
        context: Context
    ) -> Leftover.Ownership? {
        let evidence = context.evidence
        if evidence.matchesAppGroup(identifier) {
            if let others = context.otherClaimsByGroup[identifier.lowercased()], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven("metadata container memakai app group \(identifier)")
        }
        if evidence.matchesBundleID(identifier) {
            let lower = identifier.lowercased()
            if context.otherBundleIDs.contains(lower) {
                return .sharedWith(otherNamesWithBundleID(lower, context: context))
            }
            return .proven("metadata container memakai bundle id \(identifier)")
        }
        return nil
    }

    private func identifierOwnership(name: String, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        let lower = name.lowercased()
        if evidence.matchesBundleID(lower) {
            if context.otherBundleIDs.contains(lower) {
                return .sharedWith(otherNamesWithBundleID(lower, context: context))
            }
            return .proven("nama persis \(name) sama dengan bundle id")
        }
        if evidence.matchesAppGroup(lower) {
            if let others = context.otherClaimsByGroup[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven("nama persis \(name) sama dengan app group entitlement")
        }
        if evidence.claimedNames.contains(lower) {
            if let others = context.otherClaimsByName[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven("nama persis \"\(name)\" dan tidak ada app terpasang lain yang memakainya")
        }
        if evidence.matchesBundleIDPrefix(lower) {
            return .unclear
        }
        return nil
    }

    private func containerOwnership(name: String, url: URL, context: Context) -> Leftover.Ownership? {
        if let direct = identifierOwnership(name: name, context: context) { return direct }
        if let metadata = UninstallSelection.containerMetadata(at: url),
           let identifier = metadata.identifier,
           let ownership = containerIdentifierOwnership(identifier, context: context) {
            return ownership
        }
        return nil
    }

    private func groupOwnership(name: String, url: URL, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        let lower = name.lowercased()
        if let direct = identifierOwnership(name: name, context: context) { return direct }
        if let metadata = UninstallSelection.containerMetadata(at: url),
           let identifier = metadata.identifier {
            if let ownership = containerIdentifierOwnership(identifier, context: context) {
                return ownership
            }
            if evidence.matchesAppGroup(identifier) {
                if let others = context.otherClaimsByGroup[identifier.lowercased()], !others.isEmpty {
                    return .sharedWith(Array(Set(others)).sorted())
                }
                return .proven("metadata group container memakai app group \(identifier)")
            }
        }
        if evidence.matchesAppGroup(lower) {
            if let others = context.otherClaimsByGroup[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven("nama persis \(name) sama dengan app group entitlement")
        }
        return nil
    }

    private func preferencesOwnership(
        name: String,
        relativePath: String?,
        context: Context
    ) -> Leftover.Ownership? {
        let evidence = context.evidence
        guard name.lowercased().hasSuffix(".plist") else { return nil }
        let stem = String(name.dropLast(6))
        let lowerStem = stem.lowercased()
        if evidence.matchesBundleID(lowerStem) {
            return .proven("preferensi untuk bundle id \(stem)")
        }
        // ByHost is <bundle id>.<UUID>.plist; the UUID shape keeps
        // <id>.nightly.plist out of the proven set.
        if let bundleID = matchingArgumentPrefix(stem, evidence: evidence) {
            let suffix = String(stem.dropFirst(bundleID.count + 1))
            if isUUID(suffix) {
                return .proven("preferensi ByHost untuk bundle id \(bundleID)")
            }
            let lowerSuffix = suffix.lowercased()
            if lowerSuffix == "helper" || lowerSuffix.hasPrefix("helper.")
                || lowerSuffix == "shipit" || lowerSuffix.hasPrefix("shipit.") {
                return .proven("preferensi helper untuk bundle id \(bundleID)")
            }
            return .unclear
        }
        if evidence.matchesBundleIDPrefix(lowerStem) { return .unclear }
        return nil
    }

    private func savedStateOwnership(name: String, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        guard name.lowercased().hasSuffix(".savedstate") else { return nil }
        let stem = String(name.dropLast(".savedState".count))
        if evidence.matchesBundleID(stem) {
            return .proven("saved state untuk bundle id \(stem)")
        }
        if evidence.matchesBundleIDPrefix(stem) { return .unclear }
        return nil
    }

    private func applicationSupportOwnership(
        name: String,
        relativePath: String?,
        context: Context
    ) -> Leftover.Ownership? {
        let evidence = context.evidence
        let lowerName = name.lowercased()
        if let relativePath {
            let lowerRelative = relativePath.lowercased()
            if let product = evidence.crProductDirName {
                let cleaned = product.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased()
                if lowerRelative == cleaned {
                    return .proven("CrProductDirName \(product)")
                }
            }
        }
        if let direct = identifierOwnership(name: name, context: context) {
            return direct
        }
        if evidence.matchesBundleIDPrefix(lowerName) { return .unclear }
        return nil
    }

    private func helperOwnership(name: String, url: URL, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        let lower = name.lowercased()
        if let job = evidence.launchJobs.first(where: { ($0.program as NSString?)?.standardizingPath == url.standardizedFileURL.path }) {
            return .proven("program dari launchd job \(job.label)")
        }
        if evidence.matchesBundleID(lower) {
            return .proven("nama persis \(name) sama dengan bundle id")
        }
        if let bundleID = matchingArgumentPrefix(name, evidence: evidence) {
            let suffix = String(name.dropFirst(bundleID.count + 1)).lowercased()
            if suffix == "helper" || suffix.hasPrefix("helper.")
                || suffix == "shipit" || suffix.hasPrefix("shipit.") {
                return .proven("privileged helper untuk bundle id \(bundleID)")
            }
            return .unclear
        }
        if evidence.claimedNames.contains(lower) {
            if let others = context.otherClaimsByName[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven("nama persis \"\(name)\" hanya dipakai app ini")
        }
        return nil
    }

    private func genericOwnership(name: String, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        if let direct = identifierOwnership(name: name, context: context) { return direct }
        // A file such as <bundle id>.plist/.binarycookies/.bom under Caches or
        // Logs is named after the bundle id, not an arbitrary prefix sibling.
        let lower = name.lowercased()
        let stem = (lower as NSString).deletingPathExtension
        if stem != lower, evidence.matchesBundleID(stem) {
            return .proven("nama file \(name) memakai bundle id")
        }
        if let bundleID = matchingArgumentPrefix(stem, evidence: evidence) {
            let suffix = String(stem.dropFirst(bundleID.count + 1))
            if ["plist", "binarycookies", "bom", "helper", "shipit"].contains(suffix) {
                return .proven("nama file \(name) memakai bundle id \(bundleID)")
            }
            if suffix.hasPrefix("helper.") || suffix.hasPrefix("shipit.") {
                return .proven("nama file \(name) memakai bundle id \(bundleID)")
            }
            return .unclear
        }
        if evidence.matchesBundleIDPrefix(stem) { return .unclear }
        return nil
    }

    private func activeExtensions(for context: Context) -> [SystemExtensionInfo] {
        let evidence = context.evidence
        let current: [SystemExtensionInfo]
        if context.refreshExtensions {
            let installed = SystemExtensionScanner.installed(in: env)
            let ids = evidence.allBundleIDs.map { $0.lowercased() }
            let team = evidence.teamID?.lowercased()
            current = installed.filter { extensionInfo in
                guard extensionInfo.active else { return false }
                let extID = extensionInfo.bundleID.lowercased()
                if ids.contains(where: { extID == $0 || extID.hasPrefix($0 + ".") || $0.hasPrefix(extID + ".") }) {
                    return true
                }
                if let team, !team.isEmpty, extensionInfo.teamID.lowercased() == team { return true }
                return false
            }
        } else {
            current = evidence.systemExtensions.filter(\.active)
        }
        return current.sorted { $0.bundleID < $1.bundleID }
    }

    private func otherNamesWithBundleID(_ lowerID: String, context: Context) -> [String] {
        context.otherSummaries
            .filter { $0.bundleID.lowercased() == lowerID }
            .map(\.name)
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

enum LeftoverOrder {
    static func isBefore(_ lhs: Leftover, _ rhs: Leftover) -> Bool {
        if lhs.layer.rawValue != rhs.layer.rawValue { return lhs.layer.rawValue < rhs.layer.rawValue }
        if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
        return lhs.id < rhs.id
    }
}
