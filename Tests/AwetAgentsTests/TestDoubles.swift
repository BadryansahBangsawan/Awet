import Foundation
import AwetCore
@testable import AwetAgents

enum TempHome {
    static func make() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("awet-agents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func installExecutable(_ url: URL) throws {
        try write(url, "#!/bin/sh\nexit 0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    static func write(_ url: URL, _ text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    static func touch(_ url: URL, modified: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }
}

final class FakeRunningProcess: RunningProcess, @unchecked Sendable {
    let request: ProcessRequest
    private let lock = NSLock()
    private var writtenLines: [String] = []
    private var terminationCount = 0
    private var running = true
    var onLine: (@Sendable (String) -> Void)?
    var onExit: (@Sendable (Int32) -> Void)?

    init(request: ProcessRequest) {
        self.request = request
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var written: [String] {
        lock.lock()
        defer { lock.unlock() }
        return writtenLines
    }

    var writtenObjects: [[String: Any]] {
        written.compactMap { JSONValue.object($0) }
    }

    var terminationCountValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return terminationCount
    }

    func write(_ line: String) {
        lock.lock()
        writtenLines.append(line)
        lock.unlock()
    }

    func terminate() {
        lock.lock()
        terminationCount += 1
        running = false
        lock.unlock()
    }

    func emit(_ line: String) {
        onLine?(line)
    }

    func exit(_ code: Int32) {
        lock.lock()
        running = false
        lock.unlock()
        onExit?(code)
    }
}

final class FakeLauncher: ProcessLauncher, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [FakeRunningProcess] = []
    var failure: Error?

    func launch(
        _ request: ProcessRequest,
        onLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> any RunningProcess {
        if let failure { throw failure }
        let process = FakeRunningProcess(request: request)
        process.onLine = onLine
        process.onExit = onExit
        lock.lock()
        stored.append(process)
        lock.unlock()
        return process
    }

    var processes: [FakeRunningProcess] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var requests: [ProcessRequest] { processes.map(\.request) }
    var lastProcess: FakeRunningProcess? { processes.last }
}

final class FakeWatcher: SessionWatching, @unchecked Sendable {
    private let lock = NSLock()
    private var startCount = 0
    private var stopCount = 0
    private var roots: [URL] = []
    private var handler: (@Sendable () -> Void)?

    func start(watching roots: [URL], onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        startCount += 1
        self.roots = roots
        handler = onChange
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopCount += 1
        lock.unlock()
    }

    var starts: Int {
        lock.lock()
        defer { lock.unlock() }
        return startCount
    }

    var stops: Int {
        lock.lock()
        defer { lock.unlock() }
        return stopCount
    }

    var watchedRoots: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return roots
    }

    func fire() {
        lock.lock()
        let callback = handler
        lock.unlock()
        callback?()
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

final class ExitFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var code: Int32?

    func set(_ code: Int32) {
        lock.lock()
        self.code = code
        lock.unlock()
    }

    var value: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return code
    }
}

func waitFor(timeout: TimeInterval = 3, _ condition: @escaping () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

func makeDependencies(
    home: URL,
    launcher: FakeLauncher = FakeLauncher(),
    watcher: FakeWatcher = FakeWatcher(),
    now: Date = Date(timeIntervalSince1970: Fixtures.nowEpoch),
    pathVariable: String? = nil,
    isAlive: @escaping @Sendable (Int32) -> Bool = { _ in false },
    codexTimeout: TimeInterval = 0.05,
    clock: TestClock? = nil
) -> AgentServiceDependencies {
    AgentServiceDependencies(
        homeDirectory: home,
        locator: ToolLocator(homeDirectory: home, pathVariable: pathVariable, systemFolders: []),
        launcher: launcher,
        watcher: watcher,
        isProcessAlive: isAlive,
        now: { clock?.now ?? now },
        claudeQuotaReader: { url, date in ClaudeQuotaFile.read(configURL: url, now: date) },
        codexQuotaReader: CodexQuotaReader(launcher: launcher, timeout: codexTimeout)
    )
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: Fixtures.nowEpoch)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        date = date.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// Sleeps that end when the test says so.
final class Sleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var sleeping: [(seconds: TimeInterval, wake: CheckedContinuation<Void, Never>)] = []
    private var asked: [TimeInterval] = []

    /// Every sleep so far, in seconds.
    var sleeps: [TimeInterval] { lock.withLock { asked } }

    func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { wake in
            lock.withLock {
                asked.append(seconds)
                sleeping.append((seconds, wake))
            }
        }
    }

    func wakeAll() {
        let all = lock.withLock {
            defer { sleeping = [] }
            return sleeping
        }
        all.forEach { $0.wake.resume() }
    }
}
