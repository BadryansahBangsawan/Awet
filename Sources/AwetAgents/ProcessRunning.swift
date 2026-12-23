import Foundation
import Darwin

struct ProcessRequest: Equatable, Sendable {
    var executable: URL
    var arguments: [String]
    var cwd: URL?
}

protocol RunningProcess: AnyObject, Sendable {
    var isRunning: Bool { get }
    func write(_ line: String)
    func terminate()
}

protocol ProcessLauncher: Sendable {
    @discardableResult
    func launch(
        _ request: ProcessRequest,
        onLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> any RunningProcess
}

struct ProcessLaunchError: Error, Sendable {
    var code: Int32
}

/// Splits a byte stream into complete lines and tolerates garbage.
struct LineBuffer: Sendable {
    private var data = Data()
    private static let maxLine = 1_000_000

    mutating func append(_ chunk: Data) -> [String] {
        data.append(chunk)
        var lines: [String] = []
        while let index = data.firstIndex(of: 0x0A) {
            let line = Self.string(data.subdata(in: data.startIndex..<index))
            data.removeSubrange(data.startIndex...index)
            if let line { lines.append(line) }
        }
        if data.count > Self.maxLine { data.removeAll() }
        return lines
    }

    mutating func flush() -> String? {
        defer { data.removeAll() }
        return Self.string(data)
    }

    private static func string(_ data: Data) -> String? {
        var slice = data
        if slice.last == 0x0D { slice.removeLast() }
        guard !slice.isEmpty else { return nil }
        return String(data: slice, encoding: .utf8)
    }
}

/// Spawns directly with an argument list (no shell) in its own session, so the whole process group can be killed.
final class POSIXProcessLauncher: ProcessLauncher {
    /// An app started from Finder has only the folders of the system. A tool from npm is a script that looks for `node`, which
    /// lies beside it or in one of the usual two.
    static func path(for executable: URL, inherited: String?) -> String {
        let folders = [executable.deletingLastPathComponent().path] + (inherited ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
            + ToolLocator.defaultSystemFolders.map(\.path)
        var seen = Set<String>()
        return folders.filter { seen.insert($0).inserted }.joined(separator: ":")
    }

    func launch(
        _ request: ProcessRequest,
        onLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> any RunningProcess {
        var stdinPipe: [Int32] = [-1, -1]
        var stdoutPipe: [Int32] = [-1, -1]
        guard pipe(&stdinPipe) == 0 else { throw ProcessLaunchError(code: errno) }
        guard pipe(&stdoutPipe) == 0 else {
            let code = errno
            close(stdinPipe[0]); close(stdinPipe[1])
            throw ProcessLaunchError(code: code)
        }

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdinPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, stdinPipe[0])
        posix_spawn_file_actions_addclose(&actions, stdinPipe[1])
        posix_spawn_file_actions_addclose(&actions, stdoutPipe[0])
        posix_spawn_file_actions_addclose(&actions, stdoutPipe[1])
        if let cwd = request.cwd {
            posix_spawn_file_actions_addchdir_np(&actions, cwd.path)
        }

        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argvStrings = [request.executable.path] + request.arguments
        let argv: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = Self.path(for: request.executable, inherited: environment["PATH"])
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in envp { free(pointer) } }

        var pid: pid_t = 0
        let spawnCode = posix_spawn(&pid, request.executable.path, &actions, &attributes, argv, envp)
        guard spawnCode == 0 else {
            close(stdinPipe[0]); close(stdinPipe[1])
            close(stdoutPipe[0]); close(stdoutPipe[1])
            throw ProcessLaunchError(code: spawnCode)
        }

        close(stdinPipe[0])
        close(stdoutPipe[1])

        let process = POSIXRunningProcess(
            pid: pid,
            stdinFD: stdinPipe[1],
            stdoutFD: stdoutPipe[0],
            onLine: onLine,
            onExit: onExit
        )
        process.start()
        return process
    }
}

final class POSIXRunningProcess: RunningProcess, @unchecked Sendable {
    private let pid: pid_t
    private let stdinFD: Int32
    private let stdoutFD: Int32
    private let onLine: @Sendable (String) -> Void
    private let onExit: @Sendable (Int32) -> Void
    private let readQueue = DispatchQueue(label: "awet.agents.process.read")
    private let writeQueue = DispatchQueue(label: "awet.agents.process.write")
    private let lock = NSLock()

    private var lineBuffer = LineBuffer()
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var killTimer: DispatchSourceTimer?
    private var running = true
    private var stdinClosed = false
    private var stdoutClosed = false
    private var exited = false
    private var started = false

    init(
        pid: pid_t,
        stdinFD: Int32,
        stdoutFD: Int32,
        onLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) {
        self.pid = pid
        self.stdinFD = stdinFD
        self.stdoutFD = stdoutFD
        self.onLine = onLine
        self.onExit = onExit
        _ = fcntl(stdinFD, F_SETNOSIGPIPE, 1)
    }

    var processIdentifier: Int32 { pid }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()

        let source = DispatchSource.makeReadSource(fileDescriptor: stdoutFD, queue: readQueue)
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            self.closeStdout()
        }

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: readQueue)
        exit.setEventHandler { [weak self] in self?.handleExit() }

        lock.lock()
        readSource = source
        exitSource = exit
        lock.unlock()
        source.resume()
        exit.resume()
    }

    func write(_ line: String) {
        let data = Data((line + "\n").utf8)
        writeQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let closed = self.stdinClosed
            let fd = self.stdinFD
            self.lock.unlock()
            guard !closed else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                    if written > 0 {
                        offset += written
                    } else if errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
            }
        }
    }

    /// The lock is held while the signal goes out: after the exit is collected the number may belong to another process.
    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        kill(-pid, SIGTERM)
        guard killTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: writeQueue)
        timer.schedule(deadline: .now() + 2)
        timer.setEventHandler { [weak self] in self?.forceKill() }
        killTimer = timer
        timer.resume()
    }

    deinit {
        lock.lock()
        let alive = running
        let read = readSource
        let exit = exitSource
        let timer = killTimer
        running = false
        readSource = nil
        exitSource = nil
        killTimer = nil
        lock.unlock()
        timer?.cancel()
        if alive { kill(-pid, SIGKILL) }
        read?.cancel()
        exit?.cancel()
        closeStdin()
    }

    private func readAvailable() {
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 16 * 1024)
        defer { buffer.deallocate() }
        let count = Darwin.read(stdoutFD, buffer, 16 * 1024)
        if count > 0 {
            let lines = lineBuffer.append(Data(bytes: buffer, count: count))
            for line in lines { onLine(line) }
        } else if count == 0 || errno != EAGAIN {
            if let last = lineBuffer.flush() { onLine(last) }
            lock.lock()
            let source = readSource
            readSource = nil
            lock.unlock()
            source?.cancel()
        }
    }

    private func handleExit() {
        lock.lock()
        guard !exited else { lock.unlock(); return }
        exited = true
        running = false
        let timer = killTimer
        killTimer = nil
        let exit = exitSource
        exitSource = nil
        lock.unlock()
        timer?.cancel()
        exit?.cancel()
        var status: Int32 = 0
        _ = waitpid(pid, &status, 0)
        closeStdin()
        let code: Int32
        if (status & 0x7f) == 0 {
            code = (status >> 8) & 0xff
        } else {
            code = 128 + (status & 0x7f)
        }
        onExit(code)
    }

    private func forceKill() {
        lock.lock()
        defer { lock.unlock() }
        killTimer = nil
        if running { kill(-pid, SIGKILL) }
    }

    private func closeStdin() {
        lock.lock()
        let already = stdinClosed
        stdinClosed = true
        lock.unlock()
        if !already { close(stdinFD) }
    }

    private func closeStdout() {
        lock.lock()
        let already = stdoutClosed
        stdoutClosed = true
        lock.unlock()
        if !already { close(stdoutFD) }
    }
}
