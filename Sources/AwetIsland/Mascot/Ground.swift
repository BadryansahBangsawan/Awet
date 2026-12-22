import CoreGraphics

/// Something the mascot can stand on. Screen coordinates, y grows upwards.
struct Ledge: Equatable {
    /// nil is the floor: the Dock line or the bottom of the screen.
    var window: UInt32?
    var minX: CGFloat
    var maxX: CGFloat
    var y: CGFloat
}

/// One window on screen, front to back order kept by the list that holds it.
struct WindowBox: Equatable {
    var id: UInt32
    var frame: CGRect
}

struct Ground: Equatable {
    var floor: Ledge
    /// Front window first.
    var windows: [WindowBox]
    /// Nothing may leave this area.
    var area: CGRect

    static let minimumWidth: CGFloat = 160

    /// The first ledge straight below `y` at `x`. A window edge counts only where no window in front of it hides it,
    /// and only when there is room above it for a mascot of this height.
    func ledge(x: CGFloat, below y: CGFloat, height: CGFloat) -> Ledge {
        var best = floor
        for (index, window) in windows.enumerated() where stands(on: window, height: height) {
            let top = window.frame.maxY
            guard top <= y + 0.5, top > best.y, window.frame.minX <= x, x <= window.frame.maxX,
                !windows[..<index].contains(where: { $0.frame.insetBy(dx: 0, dy: -1).contains(CGPoint(x: x, y: top)) })
            else { continue }
            best = Ledge(window: window.id, minX: window.frame.minX, maxX: window.frame.maxX, y: top)
        }
        return best
    }

    /// Where a ledge is now: moved with its window, or nil when the window is closed or covered.
    func current(_ ledge: Ledge, x: CGFloat, height: CGFloat) -> Ledge? {
        guard let id = ledge.window else { return floor }
        guard let window = windows.first(where: { $0.id == id }) else { return nil }
        let moved = CGPoint(x: x + window.frame.minX - ledge.minX, y: window.frame.maxY)
        let now = self.ledge(x: moved.x, below: moved.y, height: height)
        return now.window == id ? now : nil
    }

    private func stands(on window: WindowBox, height: CGFloat) -> Bool {
        window.frame.width >= Self.minimumWidth && window.frame.maxY + height <= area.maxY && window.frame.maxY > floor.y + 20
    }
}
