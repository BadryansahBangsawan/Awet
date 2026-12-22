import Foundation
import AwetCore

struct UninstallOutcome {
    let result: AwetCore.UninstallResult
}

/// Runs the ordered uninstall: quit, stop jobs, reset permissions, move to
/// Trash, forget install records, then a fresh scan for what is left.
/// `remaining` comes only from that second scan.
struct AppUninstaller {
    let env: AppEnvironment

    func uninstall(
        plan: AwetCore.UninstallPlan,
        only ids: Set<String>,
        evidence: AppEvidence,
        otherSummaries: [InstalledAppSummary]
    ) async -> AwetCore.UninstallResult {
        let selected = plan.leftovers.filter { ids.contains($0.id) }
        var removedIDs: Set<String> = []
        var failures: [CleanResult.Failure] = []
        var trashed: [URL: URL] = [:]
        var forgottenReceipts: Set<String> = []

        var failurePaths: Set<String> = []
        func recordFailure(_ path: String, _ reason: String) {
            guard failurePaths.insert(path).inserted else { return }
            failures.append(CleanResult.Failure(path: path, reason: reason))
        }

        func scan(includePermissions: Bool, refreshExtensions: Bool) -> [Leftover] {
            let context = AppLeftoverScanner.Context(
                evidence: evidence,
                otherSummaries: otherSummaries,
                forgottenReceipts: forgottenReceipts,
                includePermissions: includePermissions,
                refreshExtensions: refreshExtensions
            )
            return AppLeftoverScanner(env: env).scan(context: context)
        }

        if let identityIssue = PathGuard.appIdentityIssue(plan.app) {
            recordFailure(plan.app.url.path, identityIssue)
            return AwetCore.UninstallResult(
                removed: [],
                remaining: scan(includePermissions: true, refreshExtensions: false),
                failures: failures,
                trashed: [:]
            )
        }

        // 1. Quit the app before any of its files move. A refusal keeps
        //    everything untouched and tells the user the app is still open.
        if !selected.isEmpty {
            guard env.quitApp(plan.app) else {
                recordFailure(plan.app.url.path, t("App masih terbuka. Tutup dulu lalu coba lagi."))
                return AwetCore.UninstallResult(
                    removed: [],
                    remaining: scan(includePermissions: true, refreshExtensions: false),
                    failures: failures,
                    trashed: [:]
                )
            }
        }

        let currentJobs = LaunchdScanner.jobs(in: env)
        var jobsByPath: [String: LaunchJob] = [:]
        for job in evidence.launchJobs { jobsByPath[job.plistURL.standardizedFileURL.path] = job }
        for job in currentJobs { jobsByPath[job.plistURL.standardizedFileURL.path] = job }

        var failedJobPaths: Set<String> = []
        var adminMoves: [AdminMove] = []
        var adminOwnedPaths: Set<String> = []
        var leftoverFailed: Set<String> = []

        func addAdminMove(source: URL, bootoutTarget: String? = nil) -> Bool {
            guard let destination = TrashLocation.destination(for: source, env: env) else {
                recordFailure(source.standardizedFileURL.path, t("Gagal memindahkan ke Tempat Sampah."))
                return false
            }
            adminMoves.append(AdminMove(source: source, destination: destination, bootoutTarget: bootoutTarget))
            return true
        }

        // 2. Stop background services. An unloaded target needs no stop; a
        //    loaded one that refuses to stop keeps its plist and is reported.
        for leftover in selected where leftover.kind == .login || leftover.kind == .background {
            guard !leftover.paths.isEmpty else { continue }
            for plistURL in leftover.paths {
                let path = plistURL.standardizedFileURL.path
                if let refusal = PathGuard.refusal(for: plistURL, env: env, app: plan.app) {
                    recordFailure(path, refusal)
                    failedJobPaths.insert(path)
                    leftoverFailed.insert(leftover.id)
                    continue
                }
                let job = jobsByPath[path] ?? LaunchdScanner.parseJob(
                    at: plistURL,
                    domain: LaunchJobStopper.domain(forPlist: plistURL, env: env)
                )
                if job.domain == .systemDaemon {
                    if adminOwnedPaths.insert(path).inserted {
                        if !addAdminMove(source: plistURL, bootoutTarget: "system/\(job.label)") {
                            leftoverFailed.insert(leftover.id)
                        }
                    }
                } else {
                    let target = LaunchJobStopper.userTarget(label: job.label, env: env)
                    switch LaunchJobStopper.stopIfLoaded(target: target, env: env) {
                    case .stopped, .notLoaded:
                        break
                    case .failed:
                        failedJobPaths.insert(path)
                        leftoverFailed.insert(leftover.id)
                        recordFailure(path, t("Layanan latar tidak bisa dihentikan."))
                    }
                }
            }
        }

        // 3. Reset permissions while the app identity is still known.
        let appPathSafe = PathGuard.refusal(for: plan.app.url, env: env, app: plan.app) == nil
        let shouldResetPermissions = appPathSafe
            && selected.contains { $0.kind == .permissions || $0.kind == .app }
            && !evidence.bundleID.isEmpty
        if shouldResetPermissions {
            let result = env.runner.run(
                executable: env.runtimeTools.tccutil,
                arguments: ["reset", "All", evidence.bundleID],
                timeout: 20
            )
            if result.succeeded || tccMeansNothingToReset(result) {
                for leftover in selected where leftover.kind == .permissions {
                    removedIDs.insert(leftover.id)
                }
            }
        }

        // 4. Move user-level files to the Trash; collect root-owned paths for
        //    the single administrator prompt.
        var pathSucceeded: [String: Bool] = [:]
        var leftoverTotalPaths: [String: Int] = [:]

        for leftover in selected {
            switch leftover.kind {
            case .permissions, .receipt, .systemExtension:
                continue
            default:
                break
            }
            leftoverTotalPaths[leftover.id] = leftover.paths.count

            for pathURL in leftover.paths {
                let path = pathURL.standardizedFileURL.path
                if let refusal = PathGuard.refusal(for: pathURL, env: env, app: plan.app) {
                    recordFailure(path, refusal)
                    continue
                }
                if failedJobPaths.contains(path) {
                    continue
                }
                if adminOwnedPaths.contains(path) {
                    continue
                }
                if env.requiresAdmin(pathURL) {
                    if adminOwnedPaths.insert(path).inserted, !addAdminMove(source: pathURL) {
                        leftoverFailed.insert(leftover.id)
                    }
                    continue
                }
                do {
                    if let destination = try env.trash(pathURL) {
                        trashed[pathURL] = destination
                    }
                    pathSucceeded[path] = true
                } catch {
                    if isPermissionError(error) {
                        if adminOwnedPaths.insert(path).inserted, !addAdminMove(source: pathURL) {
                            leftoverFailed.insert(leftover.id)
                        }
                    } else {
                        recordFailure(path, t("Gagal memindahkan ke Tempat Sampah."))
                    }
                }
            }
        }

        // Install records that live under a protected root join the same prompt.
        var adminReceiptIDs: [String] = []
        var runnerReceiptIDs: [String] = []
        var selectedReceipts: [(leftover: Leftover, packageID: String)] = []
        for leftover in selected where leftover.kind == .receipt {
            let packageID = receiptID(for: leftover, evidence: evidence)
            guard !packageID.isEmpty else {
                recordFailure(leftover.paths.first?.path ?? leftover.id, t("Catatan instal tidak punya nama."))
                continue
            }
            guard AdminScriptBuilder.isSafePackageID(packageID) else {
                recordFailure(packageID, t("Nama catatan instal tidak valid."))
                continue
            }
            let receiptPaths = leftover.paths.isEmpty ? [env.receipts] : leftover.paths
            if let refusal = receiptPaths.compactMap({
                PathGuard.refusal(for: $0, env: env, app: plan.app)
            }).first {
                recordFailure(leftover.paths.first?.path ?? leftover.id, refusal)
                continue
            }
            selectedReceipts.append((leftover, packageID))
            if receiptPaths.contains(where: { env.requiresAdmin($0) || env.requiresAdmin(env.receipts) }) {
                adminReceiptIDs.append(packageID)
            } else {
                runnerReceiptIDs.append(packageID)
            }
        }

        // 5. One administrator prompt for every root-owned move and background
        //    service. Items that cannot move stay where they are and are reported.
        if !adminMoves.isEmpty || !adminReceiptIDs.isEmpty {
            let outcome = await AdminTrashExecutor(env: env).run(
                moves: adminMoves,
                receiptIDs: adminReceiptIDs
            )
            for move in adminMoves {
                let path = move.source.standardizedFileURL.path
                if outcome.succeededPaths.contains(path) {
                    pathSucceeded[path] = true
                    if let destination = outcome.trashed[move.source] {
                        trashed[move.source] = destination
                    }
                }
            }
            for failure in outcome.failures {
                recordFailure(failure.path, failure.reason)
            }
            if outcome.scriptSucceeded {
                for packageID in adminReceiptIDs { forgottenReceipts.insert(packageID) }
            } else {
                for packageID in adminReceiptIDs {
                    recordFailure(packageID, t("Catatan instal tidak bisa dihapus."))
                }
            }
        }

        // 6. Forget install records after the files are gone.
        for (leftover, packageID) in selectedReceipts {
            if adminReceiptIDs.contains(packageID) {
                if forgottenReceipts.contains(packageID) {
                    removedIDs.insert(leftover.id)
                }
                continue
            }
            guard runnerReceiptIDs.contains(packageID) else { continue }
            let result = env.runner.run(
                executable: env.runtimeTools.pkgutil,
                arguments: ["--forget", packageID],
                timeout: 20
            )
            if result.succeeded {
                forgottenReceipts.insert(packageID)
                removedIDs.insert(leftover.id)
            } else {
                recordFailure(packageID, t("Catatan instal tidak bisa dihapus."))
            }
        }

        for leftover in selected {
            switch leftover.kind {
            case .permissions, .receipt, .systemExtension:
                continue
            default:
                break
            }
            if leftoverFailed.contains(leftover.id) { continue }
            let succeededCount = leftover.paths.filter { pathSucceeded[$0.standardizedFileURL.path] == true }.count
            if leftoverTotalPaths[leftover.id] == succeededCount, succeededCount > 0 {
                removedIDs.insert(leftover.id)
            }
        }

        // 7. Second scan: the only source of `remaining`.
        let remaining = scan(includePermissions: false, refreshExtensions: true)
        let removed = plan.leftovers.filter { ids.contains($0.id) && removedIDs.contains($0.id) }
        return AwetCore.UninstallResult(
            removed: removed,
            remaining: remaining,
            failures: failures,
            trashed: trashed
        )
    }

    // MARK: - Helpers

    private func tccMeansNothingToReset(_ result: ProcessResult) -> Bool {
        let text = (result.stdout + "\n" + result.stderr).lowercased()
        let cues = [
            "no such", "not found", "does not exist", "not registered",
            "no permission", "no record", "nothing to", "no entries",
            "unknown bundle", "unable to find",
        ]
        return cues.contains { text.contains($0) }
    }

    private func receiptID(for leftover: Leftover, evidence: AppEvidence) -> String {
        if leftover.id.hasPrefix("receipt:") {
            return String(leftover.id.dropFirst("receipt:".count))
        }
        if let path = leftover.paths.first {
            let name = path.deletingPathExtension().lastPathComponent
            return name
        }
        return ""
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        let cocoaCodes = [
            NSFileReadNoPermissionError,
            NSFileWriteNoPermissionError,
            NSFileWriteVolumeReadOnlyError,
        ]
        if nsError.domain == NSCocoaErrorDomain, cocoaCodes.contains(nsError.code) { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
            return true
        }
        return false
    }
}

/// Restores trashed items without ever overwriting something that exists.
/// Root-owned places need one more administrator prompt for the move back.
struct AppRestorer {
    let env: AppEnvironment

    func putBack(_ result: AwetCore.UninstallResult) async -> Bool {
        var allRestored = true
        let fileManager = FileManager.default
        let mappings = result.trashed.sorted { $0.key.path.count > $1.key.path.count }
        var adminMoves: [AdminMove] = []
        var userRestores: [(original: URL, trashed: URL)] = []

        for (original, trashed) in mappings {
            if PathGuard.refusal(for: original, env: env) != nil {
                allRestored = false
                continue
            }
            var sourceRoots = [env.trashDirectory]
            if let marker = trashed.path.range(of: "/.Trashes/") {
                let volumeRoot = String(trashed.path[..<marker.upperBound]) + "\(env.uid)"
                sourceRoots.append(URL(fileURLWithPath: volumeRoot, isDirectory: true))
            }
            if PathGuard.refusal(for: trashed, env: env, extraRoots: sourceRoots) != nil {
                allRestored = false
                continue
            }
            if fileManager.fileExists(atPath: original.path) || !fileManager.fileExists(atPath: trashed.path) {
                allRestored = false
                continue
            }
            if env.requiresAdmin(original) {
                adminMoves.append(AdminMove(source: trashed, destination: original))
            } else {
                userRestores.append((original, trashed))
            }
        }

        for item in userRestores {
            do {
                let parent = item.original.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: parent.path) {
                    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try fileManager.moveItem(at: item.trashed, to: item.original)
            } catch {
                allRestored = false
            }
        }

        if !adminMoves.isEmpty {
            let outcome = await AdminTrashExecutor(env: env).run(
                moves: adminMoves,
                receiptIDs: [],
                chownUID: 0
            )
            for move in adminMoves where !outcome.succeededPaths.contains(move.source.standardizedFileURL.path) {
                allRestored = false
            }
        }
        return allRestored
    }
}
