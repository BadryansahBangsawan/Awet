import Darwin
import Foundation

enum BrewProcessError: LocalizedError, Equatable {
    case timedOut
    case outputLimitExceeded

    var errorDescription: String? {
        switch self {
        case .timedOut: return "Homebrew did not finish before the operation timed out."
        case .outputLimitExceeded: return "Homebrew produced more output than Awet keeps."
        }
    }
}

struct BrewProcessOutput: Sendable {
    let stdout: Data
    let stderr: Data
    let status: Int32
}

enum BrewProcessRunner {
    static let maxCapturedBytes = 4 * 1_024 * 1_024

    static func run(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String]? = nil
    ) async throws -> BrewProcessOutput {
        let handle = BrewProcessHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let execution = BrewProcessExecution(
                    executableURL: executableURL,
                    arguments: arguments,
                    timeout: timeout,
                    environment: environment,
                    continuation: continuation
                )
                handle.attach(execution)
                execution.start()
            }
        } onCancel: {
            handle.cancel()
        }
    }
}

private final class BrewProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var execution: BrewProcessExecution?
    private var cancelled = false

    func attach(_ execution: BrewProcessExecution) {
        lock.lock()
        self.execution = execution
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { execution.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let execution = execution
        lock.unlock()
        execution?.cancel()
    }
}

private final class BrewProcessExecution: @unchecked Sendable {
    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private lazy var stdoutReader = BrewPipeReader(maxBytes: BrewProcessRunner.maxCapturedBytes) { [weak self] in
        self?.failForOutputLimit()
    }
    private lazy var stderrReader = BrewPipeReader(maxBytes: BrewProcessRunner.maxCapturedBytes) { [weak self] in
        self?.failForOutputLimit()
    }
    private let readers = DispatchGroup()
    private let timeout: TimeInterval
    private let continuation: CheckedContinuation<BrewProcessOutput, Error>
    private let lock = NSLock()
    private var startupError: Error?
    private var timedOut = false
    private var cancelled = false
    private var outputLimitExceeded = false
    private var completed = false
    private var started = false
    private var selfRetainer: BrewProcessExecution?

    init(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String]?,
        continuation: CheckedContinuation<BrewProcessOutput, Error>
    ) {
        self.timeout = timeout
        self.continuation = continuation
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        var childEnvironment = environment ?? ProcessInfo.processInfo.environment
        childEnvironment["HOMEBREW_NO_ANALYTICS"] = "1"
        childEnvironment["HOMEBREW_NO_ENV_HINTS"] = "1"
        childEnvironment["HOMEBREW_NO_ASK"] = "1"
        childEnvironment["HOMEBREW_NO_COLOR"] = "1"
        process.environment = childEnvironment
    }

    func start() {
        lock.lock()
        selfRetainer = self
        let wasCancelled = cancelled
        lock.unlock()

        readers.enter()
        stdoutReader.start(stdoutPipe.fileHandleForReading) { [readers] in readers.leave() }
        readers.enter()
        stderrReader.start(stderrPipe.fileHandleForReading) { [readers] in readers.leave() }

        if wasCancelled {
            lock.lock()
            startupError = CancellationError()
            lock.unlock()
            closeWriters()
            finishWhenDrained()
            return
        }

        process.terminationHandler = { [weak self] _ in
            self?.closeWriters()
            self?.finishWhenDrained()
        }

        do {
            try process.run()
        } catch {
            lock.lock()
            startupError = error
            lock.unlock()
            closeWriters()
            finishWhenDrained()
            return
        }

        lock.lock()
        started = true
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            terminateProcess()
        }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.terminateForTimeout()
        }
    }

    func cancel() {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        cancelled = true
        let hasStarted = started
        let running = process.isRunning
        lock.unlock()

        if !hasStarted {
            return
        } else if running {
            terminateProcess()
        } else {
            forceFinish()
        }
    }

    private func closeWriters() {
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()
    }

    private func finishWhenDrained() {
        readers.notify(queue: .global(qos: .utility)) { [weak self] in
            self?.finish()
        }
    }

    private func terminateForTimeout() {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        timedOut = true
        let running = process.isRunning
        lock.unlock()

        if running {
            terminateProcess()
        } else {
            forceFinish()
        }
    }

    private func failForOutputLimit() {
        lock.lock()
        guard !completed, !outputLimitExceeded else {
            lock.unlock()
            return
        }
        outputLimitExceeded = true
        let running = process.isRunning
        lock.unlock()

        if running {
            terminateProcess()
        } else {
            forceFinish()
        }
    }

    private func terminateProcess() {
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.process.isRunning else { return }
            Darwin.kill(self.process.processIdentifier, SIGKILL)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.forceFinish()
        }
    }

    private func forceFinish() {
        closeWriters()
        stdoutReader.stop()
        stderrReader.stop()
        finishWhenDrained()
    }

    private func finish() {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let didTimeOut = timedOut
        let wasCancelled = cancelled
        let exceededOutputLimit = outputLimitExceeded
        let launchError = startupError
        selfRetainer = nil
        lock.unlock()

        if let launchError {
            continuation.resume(throwing: launchError)
        } else if didTimeOut {
            continuation.resume(throwing: BrewProcessError.timedOut)
        } else if wasCancelled {
            continuation.resume(throwing: CancellationError())
        } else if exceededOutputLimit {
            continuation.resume(throwing: BrewProcessError.outputLimitExceeded)
        } else {
            continuation.resume(returning: BrewProcessOutput(
                stdout: stdoutReader.data,
                stderr: stderrReader.data,
                status: process.terminationStatus
            ))
        }
    }
}

private final class BrewPipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private let maxBytes: Int
    private let onLimitExceeded: @Sendable () -> Void
    private var storage = Data()
    private var finished = false
    private var limitReported = false
    private weak var handle: FileHandle?
    private var completion: (@Sendable () -> Void)?

    init(maxBytes: Int, onLimitExceeded: @escaping @Sendable () -> Void) {
        self.maxBytes = maxBytes
        self.onLimitExceeded = onLimitExceeded
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func start(_ handle: FileHandle, completion: @escaping @Sendable () -> Void) {
        lock.lock()
        self.handle = handle
        self.completion = completion
        lock.unlock()

        handle.readabilityHandler = { [weak self] readable in
            let chunk = readable.availableData
            guard let self else { return }

            self.lock.lock()
            guard !self.finished else {
                self.lock.unlock()
                return
            }
            if chunk.isEmpty {
                self.lock.unlock()
                self.stop()
            } else {
                let remaining = self.maxBytes - self.storage.count
                if remaining > 0 {
                    self.storage.append(chunk.prefix(remaining))
                }
                let exceededLimit = chunk.count > remaining && !self.limitReported
                if exceededLimit {
                    self.limitReported = true
                }
                self.lock.unlock()
                if exceededLimit {
                    self.onLimitExceeded()
                }
            }
        }
    }

    func stop() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let handle = handle
        let completion = completion
        self.handle = nil
        self.completion = nil
        lock.unlock()

        handle?.readabilityHandler = nil
        try? handle?.close()
        completion?()
    }
}
