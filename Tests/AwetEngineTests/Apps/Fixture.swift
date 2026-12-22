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
    var execute: ((String) -> Bool)?

    var scripts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _scripts
    }

    func run(_ script: String) -> Bool {
        lock.lock()
        _scripts.append(script)
        let callback = onRun
        let result = succeed
        let runner = execute
        lock.unlock()
        callback?(script)
        if let runner { return runner(script) }
        return result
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

    /// Executes the fixed admin script template against the fixture without
    /// starting a shell: launchctl checks go to the fake runner, moves use the
    /// fixture filesystem, and pkgutil --forget goes to the fake runner.
    func simulateAdminScript(_ script: String) -> Bool {
        var moveFailed = false
        var pkgutilFailed = false
        for line in script.split(separator: "\n").map(String.init) {
            let words = Fixture.shellWords(line)
            guard !words.isEmpty else { continue }
            if let mvIndex = words.firstIndex(where: { URL(fileURLWithPath: $0).lastPathComponent == "mv" }) {
                let bootoutFailed: Bool
                if let printIndex = words.firstIndex(of: "print"),
                   let bootoutIndex = words.firstIndex(of: "bootout"),
                   printIndex + 1 < words.count, bootoutIndex + 1 < words.count {
                    let launchctl = words[0]
                    let target = words[printIndex + 1]
                    let printed = runner.run(
                        executable: launchctl,
                        arguments: ["print", target],
                        timeout: 20
                    )
                    if printed.succeeded {
                        let booted = runner.run(
                            executable: launchctl,
                            arguments: ["bootout", words[bootoutIndex + 1]],
                            timeout: 20
                        )
                        bootoutFailed = !booted.succeeded
                    } else {
                        bootoutFailed = false
                    }
                } else {
                    bootoutFailed = false
                }
                if bootoutFailed { continue }
                guard mvIndex + 4 < words.count else { continue }
                let source = URL(fileURLWithPath: words[mvIndex + 3])
                let destination = URL(fileURLWithPath: words[mvIndex + 4])
                if !moveFile(source, to: destination) { moveFailed = true }
                continue
            }
            if let pkgIndex = words.firstIndex(where: { URL(fileURLWithPath: $0).lastPathComponent == "pkgutil" }) {
                if !moveFailed, let flagIndex = words.firstIndex(of: "--forget"), flagIndex + 1 < words.count {
                    let result = runner.run(
                        executable: words[pkgIndex],
                        arguments: ["--forget", words[flagIndex + 1]],
                        timeout: 20
                    )
                    if !result.succeeded { pkgutilFailed = true }
                }
            }
        }
        return !moveFailed && !pkgutilFailed
    }

    private func moveFile(_ source: URL, to destination: URL) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path),
              !manager.fileExists(atPath: destination.path) else { return false }
        do {
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    private static func shellWords(_ line: String) -> [String] {
        var words: [String] = []
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index] == "'" else {
                index = line.index(after: index)
                continue
            }
            var token = ""
            var cursor = line.index(after: index)
            while true {
                while cursor < line.endIndex && line[cursor] != "'" {
                    token.append(line[cursor])
                    cursor = line.index(after: cursor)
                }
                guard cursor < line.endIndex else { break }
                cursor = line.index(after: cursor)
                let backslash = cursor
                guard backslash < line.endIndex, line[backslash] == "\\" else { break }
                let quote = line.index(after: backslash)
                guard quote < line.endIndex, line[quote] == "'" else { break }
                let reopen = line.index(after: quote)
                guard reopen < line.endIndex, line[reopen] == "'" else { break }
                token.append("'")
                cursor = line.index(after: reopen)
            }
            words.append(token)
            index = cursor
        }
        return words
    }

    func url(_ relative: String) -> URL {
        root.appendingPathComponent(relative)
    }

    func createDirectory(_ relative: String) throws -> URL {
        let url = self.url(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func writeFile(_ relative: String, content: String = "x") throws -> URL {
        let url = self.url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }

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
