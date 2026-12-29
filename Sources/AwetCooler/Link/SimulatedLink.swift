#if DEBUG
import AwetCore
import Foundation

/// The simulated cooler in real time, for tests of the whole program. Writes "<watts> W" and the plate to a file when they change,
/// seen from the cooler's side.
final class SimulatedLink: CoolerConnecting {
    var onEvent: ((GuardEvent) -> Void)?
    private let queue: DispatchQueue
    private let log: FileHandle
    private var cooler: SimulatedCooler
    private let id = UUID()
    private var isConnected = false
    private var lastLine = ""
    private var timer: (any DispatchSourceTimer)?

    init?(queue: DispatchQueue, log path: String) {
        guard FileManager.default.createFile(atPath: path, contents: nil), let log = FileHandle(forWritingAtPath: path) else { return nil }
        self.queue = queue
        self.log = log
        cooler = SimulatedCooler(plateC: 35, at: GuardClock.now)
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
        isConnected = true
        send(.connected)
        send(.ready)
    }

    func disconnect() {
        isConnected = false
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
        let line = "\(cooler.watts) W, plate \(Int(cooler.plateC))"
        guard line != lastLine else { return }
        lastLine = line
        log.write(Data((line + "\n").utf8))
    }
}
#endif
