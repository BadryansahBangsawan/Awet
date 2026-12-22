import Foundation
import AwetCore

struct UninstallOutcome {
    let result: AwetCore.UninstallResult
}

/// Runs the ordered uninstall: quit, bootout jobs, reset permissions, Trash,
/// forget receipts, then a fresh scan for what is left. `remaining` comes only
/// from that second scan.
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

        // 1. Quit the app before any of its files move.
        if !selected.isEmpty {
            _ = env.quitApp(plan.app)
        }

        let currentJobs = LaunchdScanner.jobs(in: env)
        var jobsByPath: [String: LaunchJob] = [:]
        for job in evidence.launchJobs { jobsByPath[job.plistURL.standardizedFileURL.path] = job }
        for job in currentJobs { jobsByPath[job.plistURL.standardizedFileURL.path] = job }

        // 2. Stop launchd jobs. A failed stop keeps the plist in place and is
        //    reported; a system daemon needs the single admin batch.
        var failedJobPaths: Set<String> = []
        var adminBootoutTargets: [String] = []
        var adminRemovalPaths: [URL] = []
        var adminOwnedPaths: Set<String> = []
        var leftoverFailed: Set<String> = []

        for leftover in selected where leftover.kind == .login || leftover.kind == .background {
            guard !leftover.paths.isEmpty else { continue }
            for plistURL in leftover.paths {
                let path = plistURL.standardizedFileURL.path
                let job = jobsByPath[path] ?? LaunchdScanner.parseJob(
                    at: plistURL,
                    domain: domainForPlist(plistURL)
                )
                if job.domain == .systemDaemon {
                    let target = "system/\(job.label)"
                    adminBootoutTargets.append(target)
                    adminRemovalPaths.append(plistURL)
                    adminOwnedPaths.insert(path)
                } else {
                    let target = "gui/\(env.uid)/\(job.label)"
                    let result = env.runner.run(
                        executable: env.runtimeTools.launchctl,
                        arguments: ["bootout", target],
                        timeout: 20
                    )
                    if !result.succeeded {
                        failedJobPaths.insert(path)
                        leftoverFailed.insert(leftover.id)
                        recordFailure(path, t("Gagal menghentikan job %@.", job.label))
                    }
                }
            }
        }

        // 3. Reset permissions while the bundle id is still known.
        let shouldResetPermissions = selected.contains { $0.kind == .permissions || $0.kind == .app }
        var permissionsReset = false
        if shouldResetPermissions, !evidence.bundleID.isEmpty {
            let result = env.runner.run(
                executable: env.runtimeTools.tccutil,
                arguments: ["reset", "All", evidence.bundleID],
                timeout: 20
            )
            if result.succeeded {
                permissionsReset = true
                for leftover in selected where leftover.kind == .permissions {
                    removedIDs.insert(leftover.id)
                }
            } else {
                recordFailure(evidence.bundleID, t("Gagal mereset izin untuk %@.", evidence.bundleID))
            }
        }

        // 4. Move user-level files to the Trash; collect root-owned paths for
        //    the single administrator prompt.
        var pathSucceeded: [String: Bool] = [:]
        var leftoverSucceededPaths: [String: Int] = [:]
        var leftoverTotalPaths: [String: Int] = [:]

        for leftover in selected {
            switch leftover.kind {
            case .permissions, .receipt, .systemExtension:
                continue
            default:
                break
            }
            leftoverTotalPaths[leftover.id] = leftover.paths.count
            leftoverSucceededPaths[leftover.id] = 0

            for pathURL in leftover.paths {
                let path = pathURL.standardizedFileURL.path
                if failedJobPaths.contains(path) {
                    continue
                }
                if adminOwnedPaths.contains(path) {
                    continue
                }
                if env.requiresAdmin(pathURL) {
                    adminRemovalPaths.append(pathURL)
                    adminOwnedPaths.insert(path)
                    continue
                }
                do {
                    if let destination = try env.trash(pathURL) {
                        trashed[pathURL] = destination
                    }
                    pathSucceeded[path] = true
                    leftoverSucceededPaths[leftover.id, default: 0] += 1
                } catch {
                    if isPermissionError(error) {
                        adminRemovalPaths.append(pathURL)
                        adminOwnedPaths.insert(path)
                    } else {
                        recordFailure(path, error.localizedDescription)
                    }
                }
            }
        }

        // Receipts that live under a privileged root join the same prompt.
        var adminReceiptIDs: [String] = []
        var runnerReceiptIDs: [String] = []
        var selectedReceipts: [(leftover: Leftover, packageID: String)] = []
        for leftover in selected where leftover.kind == .receipt {
            let packageID = receiptID(for: leftover, evidence: evidence)
            guard !packageID.isEmpty else {
                recordFailure(leftover.paths.first?.path ?? leftover.id, t("Receipt tidak punya nama paket."))
                continue
            }
            guard AdminScriptBuilder.isSafePackageID(packageID) else {
                recordFailure(packageID, t("Nama paket receipt tidak valid."))
                continue
            }
            selectedReceipts.append((leftover, packageID))
            let receiptPaths = leftover.paths.isEmpty ? [env.receipts] : leftover.paths
            if receiptPaths.contains(where: { env.requiresAdmin($0) || env.requiresAdmin(env.receipts) }) {
                adminReceiptIDs.append(packageID)
            } else {
                runnerReceiptIDs.append(packageID)
            }
        }

        // Deduplicate the admin path list, preserving order.
        var uniqueAdminPaths: [URL] = []
        var seenAdminPaths: Set<String> = []
        for url in adminRemovalPaths {
            let path = url.standardizedFileURL.path
            if seenAdminPaths.insert(path).inserted { uniqueAdminPaths.append(url) }
        }

        // 5. One administrator prompt for every root-owned removal and daemon.
        let script = AdminScriptBuilder.build(
            bootouts: adminBootoutTargets,
            removalPaths: uniqueAdminPaths.map { $0.standardizedFileURL.path },
            receiptIDs: adminReceiptIDs,
            tools: env.runtimeTools
        )
        if let script {
            let succeeded = await env.escalate(script)
            if succeeded {
                for pathURL in uniqueAdminPaths {
                    let path = pathURL.standardizedFileURL.path
                    if FileManager.default.fileExists(atPath: path) {
                        recordFailure(path, t("Masih ada setelah penghapusan admin."))
                    } else {
                        pathSucceeded[path] = true
                    }
                }
                for packageID in adminReceiptIDs {
                    forgottenReceipts.insert(packageID)
                }
            } else {
                for pathURL in uniqueAdminPaths {
                    recordFailure(pathURL.standardizedFileURL.path, t("Penghapusan admin dibatalkan atau gagal."))
                }
                for packageID in adminReceiptIDs {
                    recordFailure(packageID, t("Lupa receipt admin gagal: %@.", packageID))
                }
                for target in adminBootoutTargets {
                    let label = target.hasPrefix("system/") ? String(target.dropFirst("system/".count)) : target
                    if let job = jobsByPath.values.first(where: { $0.label == label }) {
                        recordFailure(job.plistURL.path, t("Gagal menghentikan job %@.", label))
                    }
                }
            }
        }

        // 6. Forget receipts after every file is gone.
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
                recordFailure(packageID, result.stderr.isEmpty ? t("Receipt %@ gagal dilupakan.", packageID) : result.stderr)
            }
        }

        // Ordinary leftovers are removed only when all of their paths went.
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
        if permissionsReset {
            // The permission row was already counted above when selected.
            _ = permissionsReset
        }

        // 7. Second scan: the only source of `remaining`.
        let rescanContext = AppLeftoverScanner.Context(
            evidence: evidence,
            otherSummaries: otherSummaries,
            forgottenReceipts: forgottenReceipts,
            includePermissions: false,
            refreshExtensions: true
        )
        let remaining = AppLeftoverScanner(env: env).scan(context: rescanContext)
        let removed = plan.leftovers.filter { ids.contains($0.id) && removedIDs.contains($0.id) }
        return AwetCore.UninstallResult(
            removed: removed,
            remaining: remaining,
            failures: failures,
            trashed: trashed
        )
    }

    // MARK: - Helpers

    private func domainForPlist(_ url: URL) -> LaunchJob.Domain {
        let path = url.standardizedFileURL.path
        let daemons = env.systemLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true).standardizedFileURL.path
        let systemAgents = env.systemLibrary.appendingPathComponent("LaunchAgents", isDirectory: true).standardizedFileURL.path
        if path.hasPrefix(daemons + "/") { return .systemDaemon }
        if path.hasPrefix(systemAgents + "/") { return .systemAgent }
        return .userAgent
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
struct AppRestorer {
    let env: AppEnvironment

    func putBack(_ result: AwetCore.UninstallResult) async -> Bool {
        var allRestored = true
        let mappings = result.trashed.sorted { $0.key.path.count > $1.key.path.count }
        for (original, trashed) in mappings {
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: original.path) {
                allRestored = false
                continue
            }
            guard fileManager.fileExists(atPath: trashed.path) else {
                allRestored = false
                continue
            }
            do {
                let parent = original.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: parent.path) {
                    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try fileManager.moveItem(at: trashed, to: original)
            } catch {
                allRestored = false
            }
        }
        return allRestored
    }
}
