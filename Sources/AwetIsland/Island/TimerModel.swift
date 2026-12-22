import Foundation
import Observation

/// One countdown. It keeps the end time only; whoever shows it does the ticking.
@MainActor
@Observable
final class TimerModel {
    private(set) var end: Date?
    private(set) var length: TimeInterval = 0
    /// Seconds left while paused.
    private(set) var held: TimeInterval?
    var minutes = 25
    @ObservationIgnored var onDone: (Int) -> Void = { _ in }
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var alarm: Task<Void, Never>?

    var isRunning: Bool { end != nil }
    var isActive: Bool { end != nil || held != nil }

    func left(at date: Date) -> TimeInterval {
        if let end { return max(0, end.timeIntervalSince(date)) }
        return held ?? TimeInterval(minutes * 60)
    }

    func start() {
        let seconds = held ?? TimeInterval(minutes * 60)
        if held == nil { length = seconds }
        held = nil
        let end = now().addingTimeInterval(seconds)
        self.end = end
        alarm?.cancel()
        alarm = Task { [weak self] in
            // The continuous clock also counts while the Mac sleeps.
            try? await Task.sleep(for: .seconds(seconds), clock: .continuous)
            guard !Task.isCancelled, let self, self.end == end else { return }
            self.finish()
        }
    }

    func pause() {
        guard let end else { return }
        held = max(0, end.timeIntervalSince(now()))
        self.end = nil
        alarm?.cancel()
    }

    func reset() {
        alarm?.cancel()
        (end, held, length) = (nil, nil, 0)
    }

    func change(by step: Int) {
        guard !isActive else { return }
        minutes = min(max(minutes + step, 1), 180)
    }

    private func finish() {
        let done = Int((length / 60).rounded())
        reset()
        onDone(done)
    }
}
