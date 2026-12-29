import Foundation

/// One run of the guard. Nothing here waits.
protocol GuardRun: AnyObject {
    func send(_ line: Data)
    /// Ends the pipe: the guard turns the cooler off by itself and quits.
    func close()
    func kill()
}

/// `awet-cooler` as a process. Everything about it happens on its own queue; what it says arrives on the main thread.
final class GuardProgram: GuardRun, @unchecked Sendable {
    /// The guard tries for up to 5 minutes to reach a cooler that may still run.
    static let farewell: TimeInterval = 330

    private let queue = DispatchQueue(label: "com.awet.cooler.guard")
    private let process = Process()
    private let farewell: TimeInterval
    private let input = Pipe(), output = Pipe()
    private let onReport: @MainActor (GuardReport) -> Void
    private let onEnd: @MainActor () -> Void
    // Only on the queue.
    private var source: DispatchSourceRead?
    private var lines = LineReader()
    private var isOpen = false

    init(
        program: URL, folder: URL, farewell: TimeInterval = GuardProgram.farewell, onReport: @escaping @MainActor (GuardReport) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) {
        self.farewell = farewell
        self.onReport = onReport
        self.onEnd = onEnd
        process.executableURL = program
        process.arguments = [folder.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        queue.async { self.start(folder) }
    }

    func send(_ line: Data) {
        queue.async {
            guard self.isOpen else { return }
            let end = self.input.fileHandleForWriting.fileDescriptor
            (line + [UInt8(ascii: "\n")]).withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = write(end, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0, errno == EINTR { continue }
                    // The guard is gone. Its end is told by the process.
                    guard count > 0 else { return }
                    sent += count
                }
            }
        }
    }

    func close() {
        queue.async { self.closeInput() }
        DispatchQueue.global().asyncAfter(deadline: .now() + farewell) { self.killNow() }
    }

    /// Not on the queue: a write to a guard that hangs may be holding it.
    func kill() {
        killNow()
        queue.async { self.closeInput() }
    }

    private func killNow() {
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }

    private func start(_ folder: URL) {
        let writing = input.fileHandleForWriting.fileDescriptor, reading = output.fileHandleForReading.fileDescriptor
        // Another program Awet starts must not keep the pipe open, and a guard that is gone must not end Awet.
        for end in [writing, reading] { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(writing, F_SETNOSIGPIPE, 1)
        process.terminationHandler = { _ in
            self.queue.async {
                self.process.terminationHandler = nil
                self.closeInput()
                DispatchQueue.main.async { MainActor.assumeIsolated { self.onEnd() } }
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try process.run()
        } catch {
            process.terminationHandler = nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onEnd() } }
            return
        }
        isOpen = true
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        let source = DispatchSource.makeReadSource(fileDescriptor: reading, queue: queue)
        source.setEventHandler { [weak self] in self?.receive(reading) }
        source.setCancelHandler { [output] in try? output.fileHandleForReading.close() }
        self.source = source
        source.resume()
    }

    private func receive(_ end: Int32) {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = read(end, &bytes, bytes.count)
        guard count > 0 else {
            if count == 0 || errno != EINTR { source?.cancel() }
            return
        }
        for line in lines.feed(Data(bytes[..<count])) {
            guard let report = try? JSONDecoder().decode(GuardReport.self, from: line) else { continue }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onReport(report) } }
        }
    }

    private func closeInput() {
        guard isOpen else { return }
        isOpen = false
        try? input.fileHandleForWriting.close()
    }
}
