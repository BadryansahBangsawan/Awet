import AwetUI
import Foundation
import Observation

/// Motion of the Fitur Apple bubbles: they rise in, step aside for the pointer, bob for a while and then rest.
@MainActor
@Observable
final class BubbleFloat: FrameDriven {
    struct Spot: Equatable {
        var center: CGPoint
        var radius: CGFloat
    }

    /// Changes on every drawn frame; the page reads it to redraw.
    private(set) var frame = 0
    @ObservationIgnored private var x: [Spring1D] = []
    @ObservationIgnored private var y: [Spring1D] = []
    @ObservationIgnored private var spots: [Spot] = []
    @ObservationIgnored private var pointer: CGPoint?
    @ObservationIgnored private var clock = 0.0
    /// Seconds of bobbing left. Bobbing ends so a pointer left on the page costs nothing.
    @ObservationIgnored private var lively = 0.0

    static let reach: CGFloat = 46
    static let push: CGFloat = 14
    static let lively = 5.0

    /// How far a bubble steps away from the pointer.
    static func dodge(_ spot: Spot, from pointer: CGPoint) -> CGSize {
        let dx = spot.center.x - pointer.x, dy = spot.center.y - pointer.y
        let distance = hypot(dx, dy)
        let limit = spot.radius + reach
        guard distance < limit else { return .zero }
        let amount = (1 - distance / limit) * push
        guard distance > 0.5 else { return CGSize(width: 0, height: -amount) }
        return CGSize(width: dx / distance * amount, height: dy / distance * amount)
    }

    func offset(_ i: Int) -> CGSize {
        guard i < x.count else { return .zero }
        let strength = min(1, lively / 2)
        let bob = sin(clock * 2.2 + Double(i) * 1.7) * 3 * strength
        return CGSize(width: x[i].value, height: y[i].value + bob)
    }

    var isMoving: Bool { lively > 0 || !(x + y).allSatisfy(\.isSettled) }

    func appear(_ spots: [Spot], still: Bool) {
        self.spots = spots
        x = spots.map { _ in Spring1D(0, stiffness: 90, damping: 9) }
        y = spots.indices.map { i in
            var spring = Spring1D(still ? 0 : 36 + Double(i % 5) * 14, stiffness: 60, damping: 9)
            spring.target = 0
            return spring
        }
        if still { frame += 1 } else { FrameClock.shared.wake(self) }
    }

    func resize(_ spots: [Spot]) { self.spots = spots }

    func point(at point: CGPoint?, still: Bool) {
        guard !still else { return }
        pointer = point
        for (i, spot) in spots.enumerated() where i < x.count {
            let away = point.map { Self.dodge(spot, from: $0) } ?? .zero
            x[i].target = away.width
            y[i].target = away.height
        }
        if point != nil { lively = Self.lively }
        FrameClock.shared.wake(self)
    }

    /// A kick on click.
    func pop(_ i: Int, still: Bool) {
        guard !still, i < y.count else { return }
        y[i].velocity = -160
        FrameClock.shared.wake(self)
    }

    func rest() {
        pointer = nil
        lively = 0
        for i in x.indices {
            x[i].target = 0
            y[i].target = 0
            x[i].settle()
            y[i].settle()
        }
        frame += 1
        FrameClock.shared.rest(self)
    }

    func step(_ dt: Double) -> Bool {
        clock += dt
        lively = max(0, lively - dt)
        for i in x.indices {
            x[i].step(dt)
            y[i].step(dt)
        }
        frame += 1
        return isMoving
    }
}
