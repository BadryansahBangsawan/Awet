import Foundation

/// Which frame to show, and when the next one is due. Holds no timer: whoever draws asks, sleeps, and asks again.
struct SpritePlayer: Equatable, Sendable {
    static let fastest = 12.0

    /// A loop that has run for a while rests between rounds, so a mascot that works for hours costs almost nothing.
    struct Rhythm: Equatable, Sendable {
        var busy: TimeInterval
        var rest: TimeInterval
        static let nonstop = Rhythm(busy: .infinity, rest: 0)
    }

    let state: SpriteState
    let started: TimeInterval
    let frames: Int
    let fps: Double
    let loops: Bool
    let rhythm: Rhythm

    init(state: SpriteState, row: SpriteInfo.Row, at start: TimeInterval) {
        self.state = state
        started = start
        frames = max(1, row.frames)
        fps = min(max(row.fps, 0.5), Self.fastest)
        loops = row.loop
        rhythm = Self.rhythm(state)
    }

    static func rhythm(_ state: SpriteState) -> Rhythm {
        switch state {
        case .jalan, .seret, .lompat, .ngomong, .kedip: .nonstop
        case .selesai, .butuh, .bersih: Rhythm(busy: 12, rest: 2.5)
        case .kerja, .ngecas: Rhythm(busy: 8, rest: 3)
        default: Rhythm(busy: 0, rest: 4)
        }
    }

    var length: TimeInterval { Double(frames) / fps }

    func frame(at now: TimeInterval) -> Int { step(at: now).frame }

    /// nil when this picture stays: a single frame, or the end of a row that does not loop.
    func nextChange(after now: TimeInterval) -> TimeInterval? { step(at: now).next }

    func isOver(at now: TimeInterval) -> Bool { !loops && now - started >= length }

    private func step(at now: TimeInterval) -> (frame: Int, next: TimeInterval?) {
        guard frames > 1 else { return (0, nil) }
        let age = max(0, now - started)
        func within(_ local: TimeInterval, from base: TimeInterval) -> (Int, TimeInterval) {
            // The small amount keeps a wake-up exactly on a border from landing in the frame before it.
            let index = min(frames - 1, Int(local * fps + 1e-4))
            return (index, base + Double(index + 1) / fps)
        }
        if !loops {
            if age * fps + 1e-4 >= Double(frames - 1) { return (frames - 1, nil) }
            let (index, next) = within(age, from: started)
            return (index, next)
        }
        // Rounds that begin while busy are played to their end.
        let busyRounds = rhythm.busy.isInfinite ? Double.infinity : (rhythm.busy / length).rounded(.up)
        let round = ((age + 1e-4) / length).rounded(.down)
        if round < busyRounds {
            return within(age - round * length, from: started + round * length)
        }
        let calmStart = started + busyRounds * length
        let cycle = length + rhythm.rest
        let turn = max(0, ((now - calmStart + 1e-4) / cycle).rounded(.down))
        let base = calmStart + turn * cycle
        let local = max(0, now - base)
        return local + 1e-4 < length ? within(local, from: base) : (0, base + cycle + 1 / fps)
    }
}
