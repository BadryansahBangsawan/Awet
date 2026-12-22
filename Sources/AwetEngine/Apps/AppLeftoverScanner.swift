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
        let measuresSizes: Bool

        private let otherIDs: [(id: String, app: String)]
        let otherClaimsByName: [String: [String]]
        let otherClaimsByGroup: [String: [String]]

        init(
            evidence: AppEvidence,
            otherSummaries: [InstalledAppSummary],
            forgottenReceipts: Set<String> = [],
            includePermissions: Bool = true,
            refreshExtensions: Bool = false,
            measuresSizes: Bool = true
        ) {
            self.evidence = evidence
            self.otherSummaries = otherSummaries
            self.forgottenReceipts = forgottenReceipts
            self.includePermissions = includePermissions
            self.refreshExtensions = refreshExtensions
            self.measuresSizes = measuresSizes
            var byName: [String: [String]] = [:]
            var byGroup: [String: [String]] = [:]
            for summary in otherSummaries {
                for name in summary.claimedNames {
                    byName[name, default: []].append(summary.name)
                }
                for group in summary.appGroups {
                    byGroup[group.lowercased(), default: []].append(summary.name)
                }
            }
            otherIDs = otherSummaries.flatMap { summary in
                ([summary.bundleID] + summary.nestedIDs).map { ($0.lowercased(), summary.name) }
            }
            self.otherClaimsByName = byName
            self.otherClaimsByGroup = byGroup
        }

        /// Other installed apps to which `identifier` belongs at least as closely as to this one: a second copy of the
        /// same app, or an app whose longer id also starts with this id.
        func others(claiming identifier: String) -> [String] {
            let value = identifier.lowercased()
            func covers(_ id: String) -> Bool { value == id || value.hasPrefix(id + ".") }
            let own = evidence.allBundleIDs.map { $0.lowercased() }.filter(covers).map(\.count).max() ?? 0
            return Array(Set(otherIDs.filter { $0.id.count >= max(own, 1) && covers($0.id) }.map(\.app))).sorted()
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
            count: Int = 1
        ) {
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { return }
            let size = context.measuresSizes ? bytes ?? PrivateSize.total(of: standardized) : 0
            leftovers.append(Leftover(
                id: standardized.path,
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
                ownership: .proven(t("Ini app-nya sendiri."))
            )
        }

        // Caches and logs, then what the app would miss: cookies, web data and sandboxes are logins, not cache.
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
            context: context, kind: .login, layer: .deep, category: .cache, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("WebKit", isDirectory: true),
            context: context, kind: .login, layer: .deep, category: .cache, add: add)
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
            context: context, kind: .login, layer: .deep, category: .container, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Group Containers", isDirectory: true),
            context: context, kind: .login, layer: .deep, category: .groupContainer, add: add)
        scanSimpleDirectory(
            env.userLibrary.appendingPathComponent("Application Support/CrashReporter", isDirectory: true),
            context: context, kind: .cache, layer: .deep, category: .cache, add: add)

        scanApplicationSupport(
            env.userLibrary.appendingPathComponent("Application Support", isDirectory: true),
            context: context, add: add)

        // System-wide user-visible places.
        scanSimpleDirectory(
            env.systemLibrary.appendingPathComponent("Application Support", isDirectory: true),
            context: context, kind: .login, layer: .deep, category: .applicationSupport, add: add)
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
            let proof = t("Ekstensi sistem %@ masih aktif.", extensionInfo.bundleID)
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
                let shared = receipt.otherApps.map { ($0 as NSString).deletingPathExtension }
                leftovers.append(Leftover(
                    id: "receipt:\(receipt.packageID)",
                    kind: .receipt,
                    layer: .root,
                    paths: receipt.receiptURLs,
                    bytes: 0,
                    count: 1,
                    ownership: shared.isEmpty ? .proven(t("Catatan pemasangan app ini.")) : .sharedWith(shared)
                ))
            }
        }

        if context.includePermissions, evidence.bundleID.contains(".") {
            let copies = context.others(claiming: evidence.bundleID)
            leftovers.append(Leftover(
                id: "permissions:\(evidence.bundleID)",
                kind: .permissions,
                layer: .root,
                paths: [],
                bytes: 0,
                count: 1,
                ownership: copies.isEmpty ? .proven(t("Izin Mac yang pernah kamu kasih ke app ini.")) : .sharedWith(copies)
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
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int) -> Void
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
            add(url, kindFor(ownership: ownership, default: kind), layer, ownership, nil, 1)
        }
    }

    private func scanApplicationSupport(
        _ directory: URL,
        context: Context,
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int) -> Void
    ) {
        guard let vendors = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for vendor in vendors.sorted() {
            let vendorURL = directory.appendingPathComponent(vendor)
            let isVendorDir = (try? vendorURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            var nestedMatches: [(URL, Leftover.Ownership)] = []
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
                        nestedMatches.append((childURL, ownership))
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
            // A folder named after the id holds everything inside it; listing its parts again would count them twice.
            let isWhole = directOwnership != nil && (context.evidence.matchesBundleID(vendor) || context.evidence.matchesAppGroup(vendor))
            if let directOwnership, nestedMatches.isEmpty || isWhole {
                add(vendorURL, kindFor(ownership: directOwnership, default: .login), .deep, directOwnership, nil, 1)
            }
            guard !isWhole else { continue }
            let owners = context.otherClaimsByName[vendor.lowercased()] ?? context.others(claiming: vendor)
            for (url, ownership) in nestedMatches {
                // Inside the folder of another app a matching name proves nothing.
                let checked = owners.isEmpty ? ownership : .unclear
                add(url, kindFor(ownership: checked, default: .login), .deep, checked, nil, 1)
            }
        }
    }

    private func kindFor(ownership: Leftover.Ownership, default fallback: LeftoverKind) -> LeftoverKind {
        switch ownership {
        case .sharedWith: .shared
        case .unclear: .unclear
        default: fallback
        }
    }

    private func scanLaunchJobs(
        context: Context,
        add: (URL, LeftoverKind, RootLayer, Leftover.Ownership, Int64?, Int) -> Void
    ) {
        let evidence = context.evidence
        let jobs = LaunchdScanner.jobs(in: env)
        for job in jobs {
            let file = job.plistURL.deletingPathExtension().lastPathComponent
            let program = ((job.program ?? "") as NSString).lastPathComponent
            var ownership: Leftover.Ownership?
            if LaunchdScanner.programIsInsideBundle(job.program, bundleURL: evidence.appURL) {
                ownership = .proven(t("Layanan latar yang menjalankan program di dalam app ini."))
            } else {
                for name in [job.label, program, file] where ownership == nil {
                    guard let id = matchingArgumentPrefix(name, evidence: evidence) else { continue }
                    let suffix = name.dropFirst(id.count + 1).lowercased()
                    let known = suffix.isEmpty || name == program
                        || ["helper", "shipit", "updater", "agent", "daemon"].contains { suffix.hasPrefix($0) }
                    let others = context.others(claiming: name)
                    ownership = !others.isEmpty ? .sharedWith(others)
                        : known ? .proven(t("Layanan latar dengan id app ini.")) : .unclear
                }
            }
            guard let ownership else { continue }
            add(job.plistURL, kindFor(ownership: ownership, default: .background), .root, ownership, 0, 1)
        }
    }

    private func matchingArgumentPrefix(_ value: String, evidence: AppEvidence) -> String? {
        let lower = value.lowercased()
        for id in evidence.allBundleIDs.sorted(by: { $0.count > $1.count }) where id.contains(".") {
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
        guard !PathGuard.belongsToAppleOrAwet(name), !SharedNames.system.contains(name.lowercased()) else { return nil }
        let found = ownership(url: url, name: name, relativePath: relativePath, category: category, context: context)
        guard case .proven = found else { return found }
        var identifier = name.lowercased()
        for ending in [".plist", ".savedstate", ".binarycookies", ".bom"] where identifier.hasSuffix(ending) {
            identifier.removeLast(ending.count)
        }
        let others = context.others(claiming: identifier)
        return others.isEmpty ? found : .sharedWith(others)
    }

    private func ownership(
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
        switch category {
        case .preferences, .byHost:
            return preferencesOwnership(name: name, relativePath: relativePath, context: context)
        case .savedState:
            return savedStateOwnership(name: name, context: context)
        case .container, .groupContainer, .applicationScripts:
            return identifierOwnership(name: name, context: context)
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
            return .proven(t("Folder data bareng punya app ini."))
        }
        if evidence.matchesBundleID(identifier) {
            let others = context.others(claiming: identifier)
            if !others.isEmpty { return .sharedWith(others) }
            return .proven(t("Namanya persis id app ini."))
        }
        return nil
    }

    private func identifierOwnership(name: String, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        let lower = name.lowercased()
        if evidence.matchesBundleID(lower) {
            return .proven(t("Namanya persis id app ini."))
        }
        if evidence.matchesAppGroup(lower) {
            if let others = context.otherClaimsByGroup[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven(t("Folder data bareng punya app ini."))
        }
        if evidence.claimedNames.contains(lower) {
            if SharedNames.generic.contains(lower) { return .unclear }
            if let others = context.otherClaimsByName[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven(t("Namanya persis nama app ini, dan nggak ada app lain yang pakai nama itu."))
        }
        if evidence.matchesBundleIDPrefix(lower) {
            return .unclear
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
            return .proven(t("Namanya persis id app ini."))
        }
        // ByHost is <bundle id>.<UUID>.plist; the UUID shape keeps
        // <id>.nightly.plist out of the proven set.
        if let bundleID = matchingArgumentPrefix(stem, evidence: evidence) {
            let suffix = String(stem.dropFirst(bundleID.count + 1))
            if isUUID(suffix) {
                return .proven(t("Namanya persis id app ini."))
            }
            let lowerSuffix = suffix.lowercased()
            if lowerSuffix == "helper" || lowerSuffix.hasPrefix("helper.")
                || lowerSuffix == "shipit" || lowerSuffix.hasPrefix("shipit.") {
                return .proven(t("Dipakai program pembantu app ini."))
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
            return .proven(t("Namanya persis id app ini."))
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
                    return .proven(t("Folder data yang disebut di dalam app ini."))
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
        if evidence.launchJobs.contains(where: { ($0.program as NSString?)?.standardizingPath == url.standardizedFileURL.path }) {
            return .proven(t("Dipakai program pembantu app ini."))
        }
        if evidence.matchesBundleID(lower) {
            return .proven(t("Namanya persis id app ini."))
        }
        if let bundleID = matchingArgumentPrefix(name, evidence: evidence) {
            let suffix = String(name.dropFirst(bundleID.count + 1)).lowercased()
            if suffix == "helper" || suffix.hasPrefix("helper.")
                || suffix == "shipit" || suffix.hasPrefix("shipit.") {
                return .proven(t("Dipakai program pembantu app ini."))
            }
            return .unclear
        }
        if evidence.claimedNames.contains(lower) {
            if SharedNames.generic.contains(lower) { return .unclear }
            if let others = context.otherClaimsByName[lower], !others.isEmpty {
                return .sharedWith(Array(Set(others)).sorted())
            }
            return .proven(t("Namanya persis nama app ini, dan nggak ada app lain yang pakai nama itu."))
        }
        return nil
    }

    private func genericOwnership(name: String, context: Context) -> Leftover.Ownership? {
        let evidence = context.evidence
        // `<id>.binarycookies` is the cookie file of the app itself, not of an app with a longer id.
        var stem = name.lowercased()
        for ending in [".plist", ".binarycookies", ".bom"] where stem.hasSuffix(ending) { stem.removeLast(ending.count) }
        if let id = matchingArgumentPrefix(stem, evidence: evidence) {
            let suffix = stem.dropFirst(id.count + 1)
            let isOwn = suffix.isEmpty || ["helper", "shipit"].contains { suffix == $0 || suffix.hasPrefix($0 + ".") }
            return isOwn ? .proven(t("Namanya persis id app ini.")) : .unclear
        }
        return identifierOwnership(name: name, context: context)
    }

    /// By id, or by team when no other installed app claims the extension: makers ship several apps.
    private func activeExtensions(for context: Context) -> [SystemExtensionInfo] {
        let evidence = context.evidence
        let installed = context.refreshExtensions ? SystemExtensionScanner.installed(in: env) : evidence.systemExtensions
        let ids = evidence.allBundleIDs.map { $0.lowercased() }.filter { $0.contains(".") }
        return installed.filter { item in
            guard item.active else { return false }
            let id = item.bundleID.lowercased()
            if ids.contains(where: { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) { return true }
            guard let team = evidence.teamID, team == item.teamID else { return false }
            return context.others(claiming: id).isEmpty
        }
        .sorted { $0.bundleID < $1.bundleID }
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
