import AppKit
import Darwin
import Foundation
import AwetCore

struct ProcessResult: Sendable, Equatable {
    let status: Int32
    let stdout: String
    let stderr: String

    var succeeded: Bool { status == 0 }
}

/// Every command the apps piece runs goes through this seam, so tests never
/// start a real child process.
protocol ProcessRunning: AnyObject {
    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ProcessResult
}

final class SystemProcessRunner: ProcessRunning {
    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ProcessResult {
        let result = ProcessRunner.run(
            executable: URL(fileURLWithPath: executable),
            arguments: arguments,
            timeout: timeout
        )
        return ProcessResult(status: result.status, stdout: result.stdout, stderr: result.stderr)
    }
}

protocol UpdateHTTPClient: AnyObject {
    func data(from url: URL) async throws -> Data
    /// Downloads to a temporary file and returns its local URL.
    func download(from url: URL) async throws -> URL
}

final class URLSessionUpdateHTTPClient: UpdateHTTPClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func data(from url: URL) async throws -> Data {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw URLError(.unsupportedURL)
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    func download(from url: URL) async throws -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw URLError(.unsupportedURL)
        }
        let (temporary, response) = try await session.download(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let name = url.lastPathComponent.isEmpty ? "update" : url.lastPathComponent
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("awet-update-\(UUID().uuidString)")
            .appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }
}

/// Everything the apps module touches outside its own logic: file system roots,
/// child processes, network, Trash and the administrator prompt. Tests build
/// one pointing at a temporary fixture so the real home is never touched.
struct AppEnvironment {
    var home: URL
    var userLibrary: URL
    var systemLibrary: URL
    var receipts: URL
    var darwinCache: URL
    var darwinTemp: URL
    var applications: [URL]
    var shared: URL
    var trashDirectory: URL
    var runner: ProcessRunning
    var http: UpdateHTTPClient
    var uid: uid_t
    /// Paths whose removal or job control needs the administrator prompt.
    var privilegedRoots: [URL]
    var trash: (URL) throws -> URL?
    var escalate: (String) async -> AdminAnswer
    /// Who may own the folders the administrator step works in.
    var systemOwners: Set<uid_t> = [0]
    var quitApp: (AppInfo) -> Bool
    var isRunning: (String, URL?) -> Bool
    var openURL: (URL) -> Void
    /// Every place macOS knows an app with this id, also outside the Applications folders.
    var appLocations: (String) -> [URL] = { _ in [] }
    /// When the user last opened an app, as Spotlight remembers it.
    var lastOpened: (URL) -> Date? = { _ in nil }
    /// Folders the user told Awet to leave alone.
    var excludedPaths: () -> [String] = { CleanupExclusions.paths() }

    /// False when a folder with apps exists but cannot be listed: then the list of apps is not complete.
    var appFoldersAreReadable: Bool {
        applications.allSatisfy { folder in
            !FileManager.default.fileExists(atPath: folder.path)
                || (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
        }
    }
    var runtimeTools: RuntimeTools
    let appGroups = AppGroupCache()

    struct RuntimeTools {
        var launchctl: String = "/bin/launchctl"
        var tccutil: String = "/usr/bin/tccutil"
        var codesign: String = "/usr/bin/codesign"
        var pkgutil: String = "/usr/sbin/pkgutil"
        var systemextensionsctl: String = "/usr/bin/systemextensionsctl"
        var mv: String = "/bin/mv"
        var mkdir: String = "/bin/mkdir"
        var rmdir: String = "/bin/rmdir"
        var stat: String = "/usr/bin/stat"
        var sudo: String = "/usr/bin/sudo"
        var ditto: String = "/usr/bin/ditto"
        var hdiutil: String = "/usr/bin/hdiutil"
    }

    func requiresAdmin(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        for root in privilegedRoots {
            let rootPath = root.standardizedFileURL.path
            if path == rootPath { return true }
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            if path.hasPrefix(prefix) { return true }
        }
        return false
    }

    /// Under a system folder, or somewhere the user has no right to move it from.
    func needsAdmin(_ url: URL) -> Bool {
        if requiresAdmin(url) { return true }
        let parent = url.deletingLastPathComponent().path
        guard let item = FileIdentity(path: url.path), let folder = FileIdentity(path: parent) else { return false }
        if access(parent, W_OK) != 0 { return true }
        if folder.mode & S_ISVTX != 0, item.owner != uid, folder.owner != uid { return true }
        return item.isFolder && access(url.path, W_OK) != 0
    }

    static func live() -> AppEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let (cache, temp) = darwinCacheAndTemp(home: home)
        let runner = SystemProcessRunner()
        let userLibrary = home.appendingPathComponent("Library", isDirectory: true)
        let systemLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)
        let receiptRoot = URL(fileURLWithPath: "/private/var/db/receipts", isDirectory: true)
        return AppEnvironment(
            home: home,
            userLibrary: userLibrary,
            systemLibrary: systemLibrary,
            receipts: receiptRoot,
            darwinCache: cache,
            darwinTemp: temp,
            applications: [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                home.appendingPathComponent("Applications", isDirectory: true),
                URL(fileURLWithPath: "/Users/Shared", isDirectory: true),
            ],
            shared: URL(fileURLWithPath: "/Users/Shared", isDirectory: true),
            trashDirectory: home.appendingPathComponent(".Trash", isDirectory: true),
            runner: runner,
            http: URLSessionUpdateHTTPClient(),
            uid: getuid(),
            privilegedRoots: [
                systemLibrary,
                receiptRoot,
                URL(fileURLWithPath: "/var/db/receipts", isDirectory: true),
            ],
            trash: { url in
                var resulting: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                return resulting as URL?
            },
            escalate: { script in
                let appleScript = ShellQuoting.appleScript(running: script) + " with administrator privileges"
                let result = runner.run(executable: "/usr/bin/osascript", arguments: ["-e", appleScript], timeout: 900)
                if result.succeeded { return .ran(result.stdout) }
                // -128 is "user canceled" in every language.
                return result.stderr.contains("(-128)") ? .cancelled : .failed
            },
            quitApp: { app in
                let appPath = app.url.standardizedFileURL.path
                func isStillRunning() -> Bool { isRunning(app.bundleID, app.url) }
                guard isStillRunning() else { return true }
                RunningAppGuard.requestQuit(bundleIdentifier: app.bundleID, appURL: app.url)
                for helper in running(inside: appPath) { _ = helper.terminate() }
                let deadline = Date().addingTimeInterval(10)
                while Date() < deadline {
                    if !isStillRunning() { return true }
                    Thread.sleep(forTimeInterval: 0.15)
                }
                return !isStillRunning()
            },
            isRunning: isRunning,
            openURL: { url in NSWorkspace.shared.open(url) },
            appLocations: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) },
            lastOpened: { url in
                MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            },
            runtimeTools: RuntimeTools()
        )
    }

    /// Running, or one of its helpers inside the bundle is.
    private static func isRunning(_ bundleID: String, _ url: URL?) -> Bool {
        RunningAppGuard.systemIsRunning(bundleIdentifier: bundleID, appURL: url)
            || url.map { !running(inside: $0.standardizedFileURL.path).isEmpty } ?? false
    }

    private static func running(inside appPath: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { running in
            [running.executableURL, running.bundleURL].contains {
                $0?.standardizedFileURL.path.hasPrefix(appPath + "/") == true
            }
        }
    }

    static func darwinCacheAndTemp(home: URL) -> (URL, URL) {
        func confstrPath(_ name: Int32) -> URL? {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = confstr(name, &buffer, buffer.count)
            guard length > 1, let text = String(validatingUTF8: buffer) else { return nil }
            let trimmed = text.hasSuffix("/") ? String(text.dropLast()) : text
            return URL(fileURLWithPath: trimmed, isDirectory: true)
        }
        let cache = confstrPath(_CS_DARWIN_USER_CACHE_DIR)
            ?? home.appendingPathComponent("Library/Caches", isDirectory: true)
        let temp = confstrPath(_CS_DARWIN_USER_TEMP_DIR)
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return (cache, temp)
    }
}
