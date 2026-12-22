import Foundation
import AwetCore

/// Runs the ordered uninstall: check again, quit, password, stop services, reset permissions, Trash, install records, then
/// a fresh scan for what is left. `remaining` comes only from that last scan.
struct AppUninstaller {
    let env: AppEnvironment

    func uninstall(
        plan: AwetCore.UninstallPlan, only ids: Set<String>, evidence: AppEvidence, otherSummaries: [InstalledAppSummary]
    ) async -> (result: AwetCore.UninstallResult, identities: [String: FileIdentity]) {
        var removal = Removal(env: env)
        var forgotten: Set<String> = []

        func finish(_ removed: Set<String>, permissionsLeft: Bool) -> (AwetCore.UninstallResult, [String: FileIdentity]) {
            let context = AppLeftoverScanner.Context(
                evidence: evidence, otherSummaries: otherSummaries, forgottenReceipts: forgotten,
                includePermissions: permissionsLeft, refreshExtensions: true)
            let result = AwetCore.UninstallResult(
                removed: plan.leftovers.filter { removed.contains($0.id) },
                remaining: AppLeftoverScanner(env: env).scan(context: context),
                failures: removal.failures, trashed: removal.trashed)
            return (result, removal.identities)
        }

        let appPath = plan.app.url.path
        if let issue = PathGuard.appIdentityIssue(plan.app) {
            removal.fail(appPath, issue)
            return finish([], permissionsLeft: true)
        }
        if PathGuard.isLink(appPath) {
            removal.fail(appPath, t("Ini cuma pintasan. Hapus app aslinya di tempatnya."))
            return finish([], permissionsLeft: true)
        }

        let selected = stillValid(plan.leftovers.filter { ids.contains($0.id) }, evidence, otherSummaries, &removal)
        guard !selected.isEmpty else { return finish([], permissionsLeft: true) }
        guard env.quitApp(plan.app) else {
            removal.fail(appPath, t("App-nya masih kebuka. Tutup dulu, terus coba lagi."))
            return finish([], permissionsLeft: true)
        }

        let files = selected.filter { ![.permissions, .receipt, .systemExtension].contains($0.kind) }
        let removesApp = files.contains { $0.kind == .app }
        let records = wantedRecords(selected, removesApp: removesApp, app: plan.app, &removal)
        // An install record may only go after the app, and there is one password prompt: then the app goes in that step too.
        let appWithAdmin = removesApp && (env.needsAdmin(plan.app.url) || !records.isEmpty)
        let services = evidence.launchJobs + LaunchdScanner.jobs(in: env)
        // Services first: their file and program must not move while they run.
        for leftover in files.filter({ $0.kind == .background }) + files.filter({ $0.kind != .background }) {
            for url in leftover.paths {
                removal.add(url, app: plan.app, services: services, withAdmin: leftover.kind == .app && appWithAdmin)
            }
        }

        let resets = selected.contains { $0.kind == .permissions }
        guard let admin = await removal.runAdmin(
            records: records.map(\.id), app: plan.app.url, permissionsOf: resets && appWithAdmin ? evidence.bundleID : nil)
        else { return finish([], permissionsLeft: true) }
        forgotten = admin.forgotten
        for record in records where !forgotten.contains(record.id) {
            removal.fail(record.path, t("Catatan instalnya nggak bisa dihapus."))
        }

        var isReset = admin.permissionsReset
        if resets, !appWithAdmin {
            isReset = env.runner.run(
                executable: env.runtimeTools.tccutil, arguments: ["reset", "All", evidence.bundleID], timeout: 20).succeeded
        }
        removal.runOwn()

        let done = selected.filter { leftover in
            switch leftover.kind {
            case .permissions: isReset
            case .receipt: forgotten.contains(Self.recordID(leftover))
            case .systemExtension: false
            default: !leftover.paths.isEmpty && leftover.paths.allSatisfy(removal.moved)
            }
        }
        return finish(Set(done.map(\.id)), permissionsLeft: resets && !isReset)
    }

    /// The list on screen can be minutes old. Only what a new scan still finds goes, and only while it is still certain.
    private func stillValid(
        _ selected: [Leftover], _ evidence: AppEvidence, _ others: [InstalledAppSummary], _ removal: inout Removal
    ) -> [Leftover] {
        let context = AppLeftoverScanner.Context(evidence: evidence, otherSummaries: others, measuresSizes: false)
        let now = Dictionary(AppLeftoverScanner(env: env).scan(context: context).map { ($0.id, $0) }) { first, _ in first }
        return selected.filter { leftover in
            let found = now[leftover.id]
            if let found, found.paths == leftover.paths, found.tickedByDefault || !leftover.tickedByDefault { return true }
            for url in leftover.paths where FileIdentity(path: url.path) != nil {
                removal.fail(url.path, found == nil
                    ? t("Ini nggak ketemu lagi sebagai file app ini, jadi dibiarin.")
                    : t("Sekarang dipakai app lain juga, jadi dibiarin."))
            }
            return false
        }
    }

    private func wantedRecords(
        _ selected: [Leftover], removesApp: Bool, app: AppInfo, _ removal: inout Removal
    ) -> [(id: String, path: String)] {
        let appStays = !removesApp && FileIdentity(path: app.url.path) != nil
        var records: [(id: String, path: String)] = []
        for leftover in selected where leftover.kind == .receipt {
            let id = Self.recordID(leftover), path = leftover.paths.first?.path ?? leftover.id
            if appStays {
                removal.fail(path, t("Catatan instal baru bisa dihapus bareng app-nya."))
            } else if AdminScript.isSafeRecordID(id) {
                records.append((id, path))
            } else {
                removal.fail(path, t("Catatan instalnya nggak bisa dihapus."))
            }
        }
        return records
    }

    private static func recordID(_ leftover: Leftover) -> String { String(leftover.id.dropFirst("receipt:".count)) }
}

/// Restores trashed items without ever overwriting something that exists.
struct AppRestorer {
    let env: AppEnvironment

    /// `identities`: items that went with the password, by their path in the Trash. Root brings back only those exact files.
    func putBack(_ result: AwetCore.UninstallResult, identities: [String: FileIdentity]) async -> CleanResult {
        var left = CleanResult()
        guard !result.trashed.isEmpty else {
            left.failures.append(.init(path: "", reason: t("Nggak ada yang bisa dibalikin.")))
            return left
        }
        func stays(_ original: URL, _ trashed: URL, _ reason: String) {
            left.trashed[original] = trashed
            left.failures.append(.init(path: original.path, reason: reason))
        }
        var withAdmin: [(trashed: URL, original: URL, identity: FileIdentity)] = []
        // A folder comes back before what was inside it.
        for (original, trashed) in result.trashed.sorted(by: { $0.key.path.count < $1.key.path.count }) {
            guard PathGuard.refusal(for: original, env: env) == nil, isInTrash(trashed) else {
                stays(original, trashed, t("Tempat asalnya nggak aman buat ditulis."))
                continue
            }
            guard FileIdentity(path: original.path) == nil else {
                stays(original, trashed, t("File di lokasi aslinya sudah ada, jadi nggak ditimpa."))
                continue
            }
            guard FileIdentity(path: trashed.path) != nil else {
                stays(original, trashed, t("Udah nggak ada di Tong Sampah."))
                continue
            }
            if let identity = identities[trashed.path] {
                if SystemFolder.isLocked(original.deletingLastPathComponent(), owners: env.systemOwners) {
                    withAdmin.append((trashed, original, identity))
                } else {
                    stays(original, trashed, t("Tempat asalnya nggak aman buat ditulis."))
                }
                continue
            }
            do {
                try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: trashed, to: original)
            } catch {
                stays(original, trashed, t("Gagal dikembalikan: %@", error.localizedDescription))
            }
        }
        if !withAdmin.isEmpty {
            let staging = env.systemLibrary.appendingPathComponent(".awet-\(UUID().uuidString)", isDirectory: true)
            let answer = await env.escalate(AdminScript.restore(withAdmin, staging: staging, tools: env.runtimeTools))
            for item in withAdmin where FileIdentity(path: item.original.path) != item.identity {
                stays(item.original, item.trashed, answer.refusal ?? t("Isinya udah berubah, jadi nggak dibalikin."))
            }
        }
        return left
    }

    private func isInTrash(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        return !PathGuard.isLink(folder.path)
            && (folder.path == env.trashDirectory.path || folder.path.hasSuffix("/.Trashes/\(env.uid)"))
    }
}
