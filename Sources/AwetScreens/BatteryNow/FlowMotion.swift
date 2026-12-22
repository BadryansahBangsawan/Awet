import AwetUI
import Observation

/// Valves and streams of the power flow. Streams run a few seconds after a change or under the pointer,
/// then stop on their resting marks.
@MainActor
@Observable
final class FlowMotion: FrameDriven {
    struct Pipe {
        var valve = Spring1D(0, stiffness: 140, damping: 10)
        /// Water between `tail` and `head`, 0...1 along the flow.
        var head = 0.0
        var tail = 0.0
        /// Arrow position in steps; whole numbers are the resting marks.
        var shift = 0.0
        var isOpen = false
        var isReversed = false
    }

    private(set) var frame = 0
    @ObservationIgnored private(set) var pipes = [Pipe(), Pipe()]
    @ObservationIgnored private var running = 0.0
    @ObservationIgnored private var started = false
    @ObservationIgnored var isStill = false
    static let runTime = 6.0

    func update(open: [Bool], reversed: [Bool]) {
        for i in pipes.indices {
            if pipes[i].isOpen != open[i] || !started {
                pipes[i].isOpen = open[i]
                pipes[i].valve.target = open[i] ? 1 : 0
                pipes[i].tail = 0
                if open[i] { pipes[i].head = 0 }
                if !started { finish(i) }
            }
            if pipes[i].isReversed != reversed[i], pipes[i].isOpen, started {
                pipes[i].head = 0
                pipes[i].tail = 0
            }
            pipes[i].isReversed = reversed[i]
        }
        started = true
        run(Self.runTime)
    }

    func run(_ seconds: Double) {
        running = max(running, seconds)
        if isStill { settle() } else { FrameClock.shared.wake(self) }
    }

    func settle() {
        for i in pipes.indices { finish(i) }
        running = 0
        frame += 1
        FrameClock.shared.rest(self)
    }

    private func finish(_ i: Int) {
        pipes[i].valve.settle()
        pipes[i].head = pipes[i].isOpen ? 1 : 0
        pipes[i].tail = 0
        pipes[i].shift = 0
    }

    func step(_ dt: Double) -> Bool {
        running = max(0, running - dt)
        var moving = false
        for i in pipes.indices { moving = step(&pipes[i], dt) || moving }
        frame += 1
        return moving || running > 0
    }

    private func step(_ pipe: inout Pipe, _ dt: Double) -> Bool {
        pipe.valve.step(dt)
        if pipe.isOpen {
            pipe.head = min(1, pipe.head + dt / 0.35)
        } else if pipe.head > 0 {
            pipe.tail += dt / 0.35
            if pipe.tail >= 1 {
                pipe.head = 0
                pipe.tail = 0
            }
        }
        if running > 0, pipe.isOpen {
            pipe.shift += 2.5 * dt
        } else if pipe.shift != 0 {
            // Glide to the next mark.
            let next = pipe.shift.rounded(.up)
            pipe.shift += max(0.15, (next - pipe.shift) * 4) * dt
            if pipe.shift >= next - 0.004 { pipe.shift = 0 }
        }
        let filled = pipe.isOpen ? pipe.head >= 1 : pipe.head == 0
        return !(pipe.valve.isSettled && filled && pipe.shift == 0)
    }
}
