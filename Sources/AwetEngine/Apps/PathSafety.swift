import Darwin
import Foundation
import AwetCore

/// One root-owned move handed to the single administrator prompt.
struct AdminMove: Equatable {
    let source: URL
    let destination: URL
    /// When set, launchd must be asked to stop this target before the item moves.
    let bootoutTarget: String?

    init(source: URL, destination: URL, bootoutTarget: String? = nil) {
        self.source = source
        self.destination = destination
        self.bootoutTarget = bootoutTarget
    }
}

struct AdminTrashOutcome {
    let trashed: [URL: URL]
    let succeededPaths: Set<String>
    let failures: [CleanResult.Failure]
    let scriptSucceeded: Bool
}

/// Last gate before any file leaves its place. Refusals are plain sentences.
enum PathGuard {
    static func appIdentityIssue(_ app: AppInfo) -> String? {
        let id = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !name.isEmpty, !hasControl(id), !hasControl(name) else {
            return t("App ini tidak punya nama atau id yang jelas.")
        }
        let lowerID = id.lowercased()
        if lowerID == "com.apple" || lowerID.hasPrefix("com.apple.") {
            return t("App bawaan Mac tidak bisa dihapus.")
        }
        if lowerID == "com.awet" || lowerID.hasPrefix("com.awet.") || name.lowercased() == "awet" {
            return t("App ini bagian dari Awet.")
        }
        return nil
    }

    static func refusal(
        for path: String,
        env: AppEnvironment,
        app: AppInfo? = nil,
        extraRoots: [URL] = []
    ) -> String? {
        if let app, let issue = appIdentityIssue(app) { return issue }
        guard path.hasPrefix("/") else { return t("Lokasi tidak valid.") }
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return t("Lokasi kosong.") }
        guard !hasControl(path) else { return t("Nama berkas berisi karakter yang tidak didukung.") }
        let rawParts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !rawParts.isEmpty else { return t("Lokasi tidak valid.") }
        for part in rawParts {
            guard !part.isEmpty, part != ".", part != "..",
                  !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return t("Lokasi tidak valid.") }
        }
        let lowerParts = rawParts.map { $0.lowercased() }
        if path == "/System" || path.hasPrefix("/System/")
            || lowerParts.contains(where: {
                $0 == "apple" || $0.hasPrefix("com.apple")
                    || $0 == "com.awet" || $0.hasPrefix("com.awet.")
                    || $0 == "awet.app" || $0 == "awet-helper"
            }) {
            return t("Lokasi ini milik sistem atau Awet.")
        }
        let roots = contentRoots(env, extra: extraRoots).map { cleanPath($0.path) }
        guard let matchedRoot = roots
            .filter({ path.hasPrefix($0 + "/") })
            .max(by: { $0.count < $1.count })
        else {
            return t("Lokasi di luar folder yang diizinkan.")
        }
        let rootParts = matchedRoot.split(separator: "/").map(String.init)
        guard rawParts.count > rootParts.count else { return t("Lokasi di luar folder yang diizinkan.") }
        for count in rootParts.count...(rawParts.count - 1) {
            let prefix = "/" + rawParts.prefix(count).joined(separator: "/")
            if isSymlink(prefix) { return t("Folder induk tidak aman.") }
        }
        return nil
    }

    static func refusal(
        for url: URL,
        env: AppEnvironment,
        app: AppInfo? = nil,
        extraRoots: [URL] = []
    ) -> String? {
        refusal(for: url.path, env: env, app: app, extraRoots: extraRoots)
    }

    static func contentRoots(_ env: AppEnvironment, extra: [URL] = []) -> [URL] {
        var roots = [env.userLibrary, env.systemLibrary, env.receipts, env.darwinCache, env.darwinTemp, env.shared]
        roots.append(contentsOf: env.applications)
        roots.append(contentsOf: extra)
        return roots
    }

    private static func cleanPath(_ path: String) -> String {
        var value = path
        while value.count > 1 && value.hasSuffix("/") { value.removeLast() }
        return value
    }

    private static func hasControl(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    private static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }
}

/// Chooses a unique destination in the Trash of the item's own volume.
enum TrashLocation {
    static func destination(for source: URL, env: AppEnvironment) -> URL? {
        let name = source.lastPathComponent
        guard !name.isEmpty else { return nil }
        let sourcePath = source.path
        let trashPath = env.trashDirectory.path
        let sourceFolder = source.deletingLastPathComponent().path
        guard let sourceDevice = deviceID(sourcePath) ?? deviceID(sourceFolder),
              let trashDevice = deviceID(trashPath) ?? deviceID(env.trashDirectory.deletingLastPathComponent().path)
        else { return nil }
        let base: URL
        if sourceDevice == trashDevice {
            base = env.trashDirectory
        } else {
            guard let mount = mountPoint(sourcePath) ?? mountPoint(sourceFolder) else { return nil }
            base = URL(fileURLWithPath: mount, isDirectory: true)
                .appendingPathComponent(".Trashes/\(env.uid)", isDirectory: true)
        }
        return base.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    private static func deviceID(_ path: String) -> dev_t? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return info.st_dev
    }

    private static func mountPoint(_ path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let mount = withUnsafePointer(to: &info.f_mntonname) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return mount.isEmpty ? nil : mount
    }
}

enum LaunchJobStopOutcome {
    case notLoaded
    case stopped
    case failed
}

enum LaunchJobStopper {
    static func domain(forPlist url: URL, env: AppEnvironment) -> LaunchJob.Domain {
        let path = url.standardizedFileURL.path
        let daemons = env.systemLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true).standardizedFileURL.path
        let agents = env.systemLibrary.appendingPathComponent("LaunchAgents", isDirectory: true).standardizedFileURL.path
        if path.hasPrefix(daemons + "/") { return .systemDaemon }
        if path.hasPrefix(agents + "/") { return .systemAgent }
        return .userAgent
    }

    static func userTarget(label: String, env: AppEnvironment) -> String {
        "gui/\(env.uid)/\(label)"
    }

    /// `launchctl bootout` fails when the job is not loaded; treat that as
    /// nothing to stop instead of a failure.
    static func stopIfLoaded(target: String, env: AppEnvironment) -> LaunchJobStopOutcome {
        let printed = env.runner.run(
            executable: env.runtimeTools.launchctl,
            arguments: ["print", target],
            timeout: 20
        )
        guard printed.succeeded else { return .notLoaded }
        let stopped = env.runner.run(
            executable: env.runtimeTools.launchctl,
            arguments: ["bootout", target],
            timeout: 20
        )
        return stopped.succeeded ? .stopped : .failed
    }
}

/// Runs one administrator batch that moves paths to the Trash and forgets
/// receipts only after every move succeeded.
struct AdminTrashExecutor {
    let env: AppEnvironment

    func run(
        moves: [AdminMove],
        receiptIDs: [String],
        chownUID: uid_t? = nil
    ) async -> AdminTrashOutcome {
        guard !moves.isEmpty || !receiptIDs.isEmpty else {
            return AdminTrashOutcome(trashed: [:], succeededPaths: [], failures: [], scriptSucceeded: true)
        }
        let script = AdminScriptBuilder.build(
            moves: moves,
            receiptIDs: receiptIDs,
            tools: env.runtimeTools,
            chownUID: chownUID ?? env.uid
        )
        var scriptSucceeded = false
        if let script { scriptSucceeded = await env.escalate(script) }
        var trashed: [URL: URL] = [:]
        var succeededPaths: Set<String> = []
        var failures: [CleanResult.Failure] = []
        let fileManager = FileManager.default
        for move in moves {
            let source = move.source
            let destination = move.destination
            if !fileManager.fileExists(atPath: source.path), fileManager.fileExists(atPath: destination.path) {
                trashed[source] = destination
                succeededPaths.insert(source.standardizedFileURL.path)
            } else {
                let reason = move.bootoutTarget != nil
                    ? t("Layanan latar tidak bisa dihentikan.")
                    : t("Gagal memindahkan ke Tempat Sampah.")
                failures.append(CleanResult.Failure(path: source.path, reason: reason))
            }
        }
        return AdminTrashOutcome(
            trashed: trashed,
            succeededPaths: succeededPaths,
            failures: failures,
            scriptSucceeded: scriptSucceeded
        )
    }
}
