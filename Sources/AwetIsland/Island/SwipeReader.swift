import CoreGraphics

/// Turns a two-finger swipe into one step. A swipe gives one step however far it goes.
struct SwipeReader {
    enum Step: Equatable { case next, previous, down, up }
    enum Phase { case began, moved, ended }

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var fired = false
    static let distance: CGFloat = 36

    /// `dx` and `dy` follow the fingers: right and down are positive.
    mutating func read(dx: CGFloat, dy: CGFloat, phase: Phase) -> Step? {
        if phase == .began { self = SwipeReader() }
        if phase == .ended {
            self = SwipeReader()
            return nil
        }
        guard !fired else { return nil }
        x += dx
        y += dy
        let sideways = abs(x) > abs(y) * 1.4, upright = abs(y) > abs(x) * 1.4
        if sideways, abs(x) >= Self.distance {
            fired = true
            return x < 0 ? .next : .previous
        }
        if upright, abs(y) >= Self.distance {
            fired = true
            return y > 0 ? .down : .up
        }
        return nil
    }
}
