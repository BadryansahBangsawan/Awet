import Darwin
import Foundation
import AwetCore

/// Moves items to the Trash for the uninstall, the leftovers and the cache button alike: checks each path, asks for the
/// password first and once, stops services before their file moves, and remembers what really happened.
struct Removal {
    let env: AppEnvironment
    private(set) var trashed: [URL: URL] = [:]
    private(set) var identities: [String: FileIdentity] = [:]
    private(set) var failures: [CleanResult.Failure] = []
    private var admin: AdminTrash
    private var own: [(url: URL, service: String?)] = []
    private var seen: Set<String> = []

    init(env: AppEnvironment) {
        self.env = env
        admin = AdminTrash(env: env)
    }

    /// `withAdmin` items go with the password even when the user could move them.
    mutating func add(_ url: URL, app: AppInfo? = nil, services: [LaunchJob] = [], withAdmin: Bool = false) {
        guard seen.insert(url.path).inserted else { return }
        if let refusal = PathGuard.refusal(for: url, env: env, app: app) { return fail(url.path, refusal) }
        // Gone by itself, for example a temporary file the app removed when it quit.
        guard FileIdentity(path: url.path) != nil else { return }
        let job = LaunchJobStopper.job(at: url, env: env)
            ?? services.first { ($0.program as NSString?)?.standardizingPath == url.path }
        let service = job.map { LaunchJobStopper.target($0, env: env) }
        if withAdmin || env.needsAdmin(url) {
            if let refusal = admin.add(url, service: service) { fail(url.path, refusal) }
        } else {
            own.append((url, service))
        }
    }

    mutating func fail(_ path: String, _ reason: String) {
        guard !failures.contains(where: { $0.path == path }) else { return }
        failures.append(CleanResult.Failure(path: path, reason: reason))
    }

    func moved(_ url: URL) -> Bool { trashed[url] != nil }

    /// For a cache, which its app makes again: gone for good, so the room is free at once. Returns what is gone.
    mutating func delete(cache url: URL, of app: AppInfo) -> Bool {
        if let refusal = PathGuard.refusal(for: url, env: env, app: app) {
            fail(url.path, refusal)
            return false
        }
        guard !env.needsAdmin(url) else {
            fail(url.path, t("Punya sistem, jadi baru ikut hilang pas app-nya dicopot."))
            return false
        }
        do { try FileManager.default.removeItem(at: url) } catch {
            guard FileIdentity(path: url.path) != nil else { return true }
            fail(url.path, Self.isPermission(error)
                ? t("macOS nggak ngizinin. Cek izin Awet di Setelan Sistem > Privasi & Keamanan.") : t("Nggak bisa dihapus."))
            return false
        }
        return true
    }

    /// Nil when the user did not give the password and nothing was touched: then the rest must not start either.
    mutating func runAdmin(
        records: [String] = [], app: URL? = nil, permissionsOf: String? = nil
    ) async -> AdminTrashOutcome? {
        let outcome = await admin.run(records: records, app: app, permissionsOf: permissionsOf)
        trashed.merge(outcome.trashed) { _, new in new }
        identities.merge(outcome.identities) { _, new in new }
        for failure in outcome.failures { fail(failure.path, failure.reason) }
        return outcome.answer.refusal != nil && outcome.trashed.isEmpty ? nil : outcome
    }

    mutating func runOwn() {
        for (url, service) in own {
            if let service, !LaunchJobStopper.stop(target: service, env: env) {
                fail(url.path, t("Layanan latarnya nggak mau berhenti."))
                continue
            }
            do {
                trashed[url] = try env.trash(url) ?? url
            } catch {
                guard FileIdentity(path: url.path) != nil else { continue }
                fail(url.path, Self.isPermission(error)
                    ? t("macOS nggak ngizinin. Cek izin Awet di Setelan Sistem > Privasi & Keamanan.")
                    : t("Nggak bisa dipindah ke Tong Sampah."))
            }
        }
    }

    private static func isPermission(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain
            ? [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code)
            : error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(error.code)
    }
}
