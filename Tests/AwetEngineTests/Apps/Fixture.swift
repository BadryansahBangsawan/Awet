import Foundation
import AwetCore
@testable import AwetEngine

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ entry: String) {
        lock.lock()
        storage.append(entry)
        lock.unlock()
    }

    var entries: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func index(ofPrefix prefix: String) -> Int? {
        entries.firstIndex { $0.hasPrefix(prefix) }
    }
}

final class FakeRunner: ProcessRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private let log: EventLog?
    var handler: (String, [String]) -> ProcessResult = { _, _ in
        ProcessResult(status: 0, stdout: "", stderr: "")
    }

    init(log: EventLog? = nil) {
        self.log = log
    }

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> ProcessResult {
        let call = Call(executable: executable, arguments: arguments)
        lock.lock()
        _calls.append(call)
        lock.unlock()
        let name = URL(fileURLWithPath: executable).lastPathComponent
        log?.append("run \(name) \(arguments.joined(separator: " "))")
        return handler(executable, arguments)
    }
}

final class FakeHTTP: UpdateHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var dataByURL: [String: Data] = [:]
    private var downloadByURL: [String: URL] = [:]
    private(set) var requests: [String] = []

    func setData(_ data: Data, for url: String) {
        lock.lock()
        dataByURL[url] = data
        lock.unlock()
    }

    func setDownload(_ file: URL, for url: String) {
        lock.lock()
        downloadByURL[url] = file
        lock.unlock()
    }

    func data(from url: URL) async throws -> Data {
        lock.lock()
        requests.append(url.absoluteString)
        let value = dataByURL[url.absoluteString]
        lock.unlock()
        guard let value else { throw URLError(.fileDoesNotExist) }
        return value
    }

    func download(from url: URL) async throws -> URL {
        lock.lock()
        requests.append(url.absoluteString)
        let value = downloadByURL[url.absoluteString]
        lock.unlock()
        guard let value else { throw URLError(.fileDoesNotExist) }
        return value
    }
}

final class AdminRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _scripts: [String] = []
    var succeed = true
    var onRun: ((String) -> Void)?
    var execute: ((String) -> AdminAnswer)?

    var scripts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _scripts
    }

    func run(_ script: String) -> AdminAnswer {
        lock.lock()
        _scripts.append(script)
        let callback = onRun
        let result = succeed
        let runner = execute
        lock.unlock()
        callback?(script)
        if let runner { return runner(script) }
        return result ? .ran("") : .cancelled
    }
}

final class Fixture {
    let root: URL
    let runner: FakeRunner
    let http: FakeHTTP
    let log: EventLog
    let admin: AdminRecorder
    let trashDirectory: URL
    var env: AppEnvironment

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("awet-apps-\(UUID().uuidString)", isDirectory: true)
        trashDirectory = root.appendingPathComponent("Trash", isDirectory: true)
        let log = EventLog()
        let runner = FakeRunner(log: log)
        let http = FakeHTTP()
        let admin = AdminRecorder()
        self.log = log
        self.runner = runner
        self.http = http
        self.admin = admin

        let home = root.appendingPathComponent("home", isDirectory: true)
        let userLibrary = home.appendingPathComponent("Library", isDirectory: true)
        let systemLibrary = root.appendingPathComponent("Library", isDirectory: true)
        let receipts = root.appendingPathComponent("private/var/db/receipts", isDirectory: true)
        let darwinCache = root.appendingPathComponent("var/folders/xx/C", isDirectory: true)
        let darwinTemp = root.appendingPathComponent("var/folders/xx/T", isDirectory: true)
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        let shared = root.appendingPathComponent("Users/Shared", isDirectory: true)

        let directories: [URL] = [
            home,
            userLibrary,
            userLibrary.appendingPathComponent("Caches", isDirectory: true),
            userLibrary.appendingPathComponent("Logs", isDirectory: true),
            userLibrary.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true),
            userLibrary.appendingPathComponent("Preferences", isDirectory: true),
            userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true),
            userLibrary.appendingPathComponent("Saved Application State", isDirectory: true),
            userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true),
            userLibrary.appendingPathComponent("WebKit", isDirectory: true),
            userLibrary.appendingPathComponent("Application Support", isDirectory: true),
            userLibrary.appendingPathComponent("Application Support/CrashReporter", isDirectory: true),
            userLibrary.appendingPathComponent("Containers", isDirectory: true),
            userLibrary.appendingPathComponent("Group Containers", isDirectory: true),
            userLibrary.appendingPathComponent("Application Scripts", isDirectory: true),
            userLibrary.appendingPathComponent("LaunchAgents", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            systemLibrary,
            systemLibrary.appendingPathComponent("Application Support", isDirectory: true),
            systemLibrary.appendingPathComponent("Caches", isDirectory: true),
            systemLibrary.appendingPathComponent("Logs", isDirectory: true),
            systemLibrary.appendingPathComponent("Preferences", isDirectory: true),
            systemLibrary.appendingPathComponent("LaunchAgents", isDirectory: true),
            systemLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true),
            systemLibrary.appendingPathComponent("PrivilegedHelperTools", isDirectory: true),
            receipts,
            darwinCache,
            darwinTemp,
            applications,
            shared,
            trashDirectory,
        ]
        for directory in directories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let trashDirectory = trashDirectory
        let logForTrash = log
        env = AppEnvironment(
            home: home,
            userLibrary: userLibrary,
            systemLibrary: systemLibrary,
            receipts: receipts,
            darwinCache: darwinCache,
            darwinTemp: darwinTemp,
            applications: [applications, home.appendingPathComponent("Applications", isDirectory: true)],
            shared: shared,
            trashDirectory: trashDirectory,
            runner: runner,
            http: http,
            uid: 501,
            privilegedRoots: [systemLibrary, receipts],
            trash: { url in
                let destination = trashDirectory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
                try FileManager.default.moveItem(at: url, to: destination)
                logForTrash.append("trash \(url.lastPathComponent)")
                return destination
            },
            escalate: { script in admin.run(script) },
            systemOwners: [0, getuid()],
            quitApp: { app in
                log.append("quit \(app.bundleID)")
                return true
            },
            isRunning: { _, _ in false },
            openURL: { url in log.append("open \(url.absoluteString)") },
            runtimeTools: .init()
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs the administrator script in a real `/bin/sh`, without rights, on the fixture folders. launchctl, pkgutil,
    /// tccutil, sudo are small stand-ins: `loaded` lists running services, `stuck` those that refuse to stop.
    func useRealShell(loaded: [String] = [], stuck: [String] = [], launchctlBroken: Bool = false) throws {
        let bin = try createDirectory("bin")
        try Data(loaded.map { $0 + "\n" }.joined().utf8).write(to: bin.appendingPathComponent("loaded"))
        try Data(stuck.map { $0 + "\n" }.joined().utf8).write(to: bin.appendingPathComponent("stuck"))
        let here = ShellQuoting.singleQuoted(bin.path)
        let tools = [
            "launchctl": """
            [ "$1" = asuser ] && { shift 2; exec "$@"; }
            \(launchctlBroken ? "exit 5" : "")
            if [ "$1" = print ]; then grep -qxF -- "$2" \(here)/loaded && exit 0; exit 113; fi
            grep -qxF -- "$2" \(here)/stuck && exit 5
            grep -vxF -- "$2" \(here)/loaded > \(here)/next; mv \(here)/next \(here)/loaded
            """,
            "pkgutil": "",
            "tccutil": "",
            "sudo": "shift 2; exec \"$@\"",
        ]
        for (name, body) in tools {
            let url = bin.appendingPathComponent(name)
            try Data("#!/bin/sh\necho \(name) \"$@\" >> \(here)/log\n\(body)\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        env.runtimeTools.launchctl = bin.appendingPathComponent("launchctl").path
        env.runtimeTools.pkgutil = bin.appendingPathComponent("pkgutil").path
        env.runtimeTools.sudo = bin.appendingPathComponent("sudo").path
        env.runtimeTools.tccutil = bin.appendingPathComponent("tccutil").path
        admin.execute = { script in
            let run = ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], timeout: 20)
            return run.status == 0 ? .ran(run.stdout) : .failed
        }
    }

    /// What the stand-in tools were asked to do as administrator.
    var adminCalls: [String] {
        ((try? String(contentsOf: url("bin/log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func url(_ relative: String) -> URL {
        root.appendingPathComponent(relative)
    }

    func exists(_ relative: String) -> Bool { access(url(relative).path, F_OK) == 0 }

    @discardableResult
    func createDirectory(_ relative: String) throws -> URL {
        let url = self.url(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func writeFile(_ relative: String, content: String = "x") throws -> URL {
        let url = self.url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }

    @discardableResult
    func writePlist(_ relative: String, _ dictionary: [String: Any]) throws -> URL {
        let url = self.url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        try data.write(to: url)
        return url
    }

    @discardableResult
    func makeApp(
        at relativePath: String = "Applications/Fixture.app",
        bundleID: String,
        name: String,
        version: String = "1.0",
        executable: String = "Fixture",
        crProductDirName: String? = nil,
        extraInfo: [String: Any] = [:]
    ) throws -> AppInfo {
        let appURL = url(relativePath)
        try FileManager.default.createDirectory(
            at: appURL.appendingPathComponent("Contents/MacOS"),
            withIntermediateDirectories: true
        )
        var info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleDisplayName": name,
            "CFBundleShortVersionString": version,
            "CFBundleExecutable": executable,
        ]
        if let crProductDirName { info["CrProductDirName"] = crProductDirName }
        for (key, value) in extraInfo { info[key] = value }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
        try Data().write(to: appURL.appendingPathComponent("Contents/MacOS/\(executable)"))
        return AppInfo(
            url: appURL,
            bundleID: bundleID,
            name: name,
            version: version,
            appBytes: nil,
            isProtected: false
        )
    }

    @discardableResult
    func createContainer(_ relativePath: String, identifier: String, creator: String? = nil) throws -> URL {
        let directory = try createDirectory(relativePath)
        var plist: [String: Any] = ["MCMMetadataIdentifier": identifier]
        if let creator { plist["MCMMetadataCreator"] = creator }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: directory.appendingPathComponent(".com.apple.containermanagerd.metadata.plist"))
        return directory
    }

    static func entitlementsXML(groups: [String]) -> String {
        var items = ""
        for group in groups {
            items += "<string>\(group)</string>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>com.apple.security.application-groups</key><array>\(items)</array></dict></plist>
        """
    }

    static func appcastXML(version: String, url: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><title>Fixture</title>
        <item>
          <title>2.0</title>
          <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
          <enclosure url="\(url)" sparkle:version="\(version)" length="100" type="application/octet-stream"/>
        </item>
        </channel></rss>
        """
    }

    /// Configures codesign responses for the usual apps used by a test.
    func configureCodesign(
        teamByPath: [String: String] = [:],
        entitlementsByPath: [String: [String]] = [:],
        failingVerifyPaths: Set<String> = [],
        pkgutilFiles: [String: [String]] = [:],
        extensionsOutput: String = ""
    ) {
        let runner = self.runner
        // By file, not by name: the update moves the new version around before it is checked.
        let teamByFile = Dictionary(
            teamByPath.compactMap { path, team in FileIdentity(path: path).map { ($0.inode, team) } }) { first, _ in first }
        runner.handler = { executable, arguments in
            let tool = URL(fileURLWithPath: executable).lastPathComponent
            if tool == "pkgutil" {
                if arguments.first == "--files", arguments.count >= 2 {
                    if let files = pkgutilFiles[arguments[1]] {
                        return ProcessResult(status: 0, stdout: files.joined(separator: "\n"), stderr: "")
                    }
                    return ProcessResult(status: 1, stdout: "", stderr: "no receipt")
                }
                return ProcessResult(status: 0, stdout: "", stderr: "")
            }
            if tool == "systemextensionsctl" {
                return ProcessResult(status: 0, stdout: extensionsOutput, stderr: "")
            }
            guard tool == "codesign" else {
                return ProcessResult(status: 0, stdout: "", stderr: "")
            }
            let target = arguments.last ?? ""
            if arguments.contains("--entitlements") {
                let groups = entitlementsByPath[target] ?? entitlementsByPath.first(where: { target.hasPrefix($0.key) })?.value ?? []
                return ProcessResult(status: 0, stdout: Fixture.entitlementsXML(groups: groups), stderr: "")
            }
            if arguments.contains("--verify") {
                if failingVerifyPaths.contains(where: { target == $0 || target.hasPrefix($0) }) {
                    return ProcessResult(status: 1, stdout: "", stderr: "invalid signature")
                }
                let requirement = arguments.first { $0.hasPrefix("-R=") }
                if let requirement, let team = FileIdentity(path: target).flatMap({ teamByFile[$0.inode] }),
                   !requirement.contains("\"\(team)\"") {
                    return ProcessResult(status: 3, stdout: "", stderr: "does not satisfy its designated requirement")
                }
                return ProcessResult(status: 0, stdout: "", stderr: "")
            }
            if arguments.contains("-dvv") {
                let team = teamByPath[target] ?? teamByPath.first(where: { target.hasPrefix($0.key) })?.value
                let line = team.map { "TeamIdentifier=\($0)" } ?? "TeamIdentifier=not set"
                return ProcessResult(status: 0, stdout: line, stderr: "")
            }
            return ProcessResult(status: 0, stdout: "", stderr: "")
        }
    }
}
