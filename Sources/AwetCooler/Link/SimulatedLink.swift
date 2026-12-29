#if DEBUG
import AwetCore
import Foundation

/// The simulated cooler in real time, for tests of the whole program. Writes "<watts> W" and the plate to a file when they change,
/// seen from the cooler's side. A new guard finds the cooler as the last line of that file left it. While a file `<log>.away` exists
/// it is out of reach, and goes on by itself.
final class SimulatedLink: CoolerConnecting {
    var onEvent: ((GuardEvent) -> Void)?
    private let queue: DispatchQueue
    private let log: FileHandle
    private var cooler: SimulatedCooler
    private let id = UUID()
    private var isConnected = false
    private var isAwaited = false
    private let away: String
    private var isInReach: Bool { access(away, F_OK) != 0 }
    private var lastLine = ""
    private var timer: (any DispatchSourceTimer)?

    init?(queue: DispatchQueue, log path: String) {
        let before = (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n").last?.split(separator: " ")
        guard FileManager.default.fileExists(atPath: path) || FileManager.default.createFile(atPath: path, contents: nil),
            let log = FileHandle(forWritingAtPath: path), (try? log.seekToEnd()) != nil
        else { return nil }
        away = path + ".away"
        self.queue = queue
        self.log = log
        cooler = SimulatedCooler(
            plateC: before?.last.flatMap { Double($0) } ?? 35, watts: before?.first.flatMap { Int($0) } ?? 0, at: GuardClock.now)
    }

    func open() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.note() }
        timer.resume()
        self.timer = timer
        send(.radio(.on))
    }

    func search() { send(.found(id, signal: -50)) }
    func stopSearch() {}

    func connect(_ cooler: UUID) {
        isAwaited = true
        answerIfNear()
    }

    private func answerIfNear() {
        guard isAwaited, isInReach else { return }
        (isAwaited, isConnected) = (false, true)
        send(.connected)
        send(.ready)
    }

    func disconnect() {
        (isAwaited, isConnected) = (false, false)
        send(.lost)
    }

    func write(_ command: CoolerCommand) {
        // The file is never behind what the guard reads.
        note()
        guard isConnected, let answer = cooler.receive(command.bytes, at: GuardClock.now), let reading = CoolerReading(frame: answer, date: Date())
        else { return }
        send(.reading(reading))
    }

    private func send(_ event: GuardEvent) { queue.async { [weak self] in self?.onEvent?(event) } }

    private func note() {
        cooler.advance(to: GuardClock.now)
        if isConnected, !isInReach {
            isConnected = false
            send(.lost)
        }
        answerIfNear()
        let line = "\(cooler.watts) W, plate \(Int(cooler.plateC))"
        guard line != lastLine else { return }
        lastLine = line
        log.write(Data((line + "\n").utf8))
    }
}
#endif
