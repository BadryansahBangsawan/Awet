import AwetCore
import Foundation

enum GuardClock {
    /// Seconds that also pass while the Mac sleeps, and that nobody can set back.
    static var now: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
}

/// The program `awet-cooler`: joins the pipe from Awet, Awet's process, sleep, signals and the cooler to `GuardCore`.
public final class CoolerGuard {
    private let queue = DispatchQueue(label: "com.awet.cooler", qos: .userInitiated)
    private let link: any CoolerConnecting
    private let lock: GuardLock
    private let mark: GuardMark
    private var core = GuardCore()
    private var lines = LineReader()
    private var timer: (any DispatchSourceTimer)?
    private var sources: [any DispatchSourceProtocol] = []
    private var input: (any DispatchSourceRead)?
    private var power: PowerWatch?

    /// `awet-cooler <folder for its lock file>`
    public static func run() -> Never {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let folder = arguments.first, let lock = GuardLock(folder: folder) else {
            fail("usage: awet-cooler <folder>   started by Awet, orders come on standard input")
        }
        let made = CoolerGuard(lock: lock, mark: GuardMark(folder: URL(filePath: folder)), arguments: Array(arguments.dropFirst()))
        made.queue.async { made.start() }
        withExtendedLifetime(made) { dispatchMain() }
    }

    private static func fail(_ text: String) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(64)
    }

    private init(lock: GuardLock, mark: GuardMark, arguments: [String]) {
        self.lock = lock
        self.mark = mark
        #if DEBUG
        if arguments.count == 2, arguments[0] == "--simulated" {
            guard let simulated = SimulatedLink(queue: queue, log: arguments[1]) else { Self.fail("cannot write \(arguments[1])") }
            link = simulated
            return
        }
        #endif
        link = BluetoothLink(queue: queue)
    }

    private func start() {
        // Awet may be gone while the cooler still has to be turned off.
        signal(SIGPIPE, SIG_IGN)
        // A frozen Awet reads nothing. Its full pipe must not stop the guard.
        _ = fcntl(STDOUT_FILENO, F_SETFL, fcntl(STDOUT_FILENO, F_GETFL) | O_NONBLOCK)
        link.onEvent = { [weak self] in self?.handle($0) }

        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            watch(DispatchSource.makeSignalSource(signal: number, queue: queue)) { $0.handle(.quit) }
        }
        let parent = getppid()
        if parent > 1 { watch(DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: queue)) { $0.handle(.awetGone) } }
        // It may have ended before anybody watched.
        if parent <= 1 || getppid() != parent { handle(.awetGone) }

        // Without word of sleep the cooler would go on under a sleeping Mac.
        guard let power = PowerWatch(queue: queue, onEvent: { [weak self] in self?.handle($0) }) else { Self.fail("macOS does not tell about sleep") }
        self.power = power
        _ = fcntl(STDIN_FILENO, F_SETFL, fcntl(STDIN_FILENO, F_GETFL) | O_NONBLOCK)
        let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: queue)
        self.input = input
        watch(input) { $0.readOrders() }
        waitUntilAlone()
    }

    private func watch(_ source: any DispatchSourceProtocol, _ event: @escaping (CoolerGuard) -> Void) {
        source.setEventHandler { [weak self] in if let self { event(self) } }
        source.resume()
        sources.append(source)
    }

    private func readOrders() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        if count > 0 {
            lines.orders(in: Data(buffer[..<count])).forEach { handle(.order($0)) }
        } else if count == 0 || errno != EAGAIN && errno != EINTR {
            // The closed pipe would report itself forever.
            input?.cancel()
            handle(.awetGone)
        }
    }

    private func handle(_ event: GuardEvent) {
        if !core.isAlone { core.isMarkedByOther = mark.isSet }
        var isMarked: Bool?
        for action in core.handle(event, at: GuardClock.now) {
            switch action {
            case .open: link.open()
            case .search: link.search()
            case .stopSearch: link.stopSearch()
            case .connect(let cooler): link.connect(cooler)
            case .disconnect: link.disconnect()
            case .write(let command): link.write(command)
            case .setMark(let cooler): isMarked = mark.set(cooler)
            case .clearMark: mark.clear()
            case .report(let report): send(report)
            case .allowSleep: power?.allowSleep()
            case .exit: exit(0)
            case .giveUp: Self.fail("another guard holds the lock and does not end")
            }
        }
        if let isMarked { return handle(.marked(isMarked)) }
        timer?.cancel()
        timer = nil
        guard let next = core.nextTick else { return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + max(0, next - GuardClock.now), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.handle(.tick) }
        timer.resume()
        self.timer = timer
    }

    /// The guard before may still be turning the cooler off. Orders are heard and answered meanwhile. Its mark counts only once it is gone.
    private func waitUntilAlone() {
        handle(.tick)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, lock, queue] in
            lock.wait()
            queue.async { self.map { $0.handle(.alone(mayRun: $0.mark.isSet, cooler: $0.mark.cooler)) } }
        }
    }

    /// Shorter than PIPE_BUF, so a line goes out whole or, when Awet does not read, not at all.
    private func send(_ report: GuardReport) {
        guard var line = try? JSONEncoder().encode(report) else { return }
        line.append(UInt8(ascii: "\n"))
        line.withUnsafeBytes { _ = Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
    }
}
