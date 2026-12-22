import CoreGraphics
import Foundation

/// Position and movement of the mascot. Pure: the driver gives it time and ground, and moves the window to `feet`.
struct MascotBody: Equatable {
    var feet: CGPoint
    var velocity: CGVector = .zero
    /// nil while in the air or in the user's hand.
    var ledge: Ledge?
    var walkTo: CGFloat?
    /// Where the hand wants the feet to be.
    var hand: CGPoint?
    /// Tilt of a carried or thrown body, in radians.
    var swing: CGFloat = 0
    private var swingSpeed: CGFloat = 0

    /// Points a second. Follows from the stride of the drawn walk.
    var walkSpeed: CGFloat = 78
    /// Half the width that must stay on the screen, and the full height.
    var halfWidth: CGFloat
    var height: CGFloat

    static let gravity: CGFloat = 2100
    static let fastest: CGFloat = 2600

    enum Event: Equatable { case landed(speed: CGFloat), arrived, bumped }

    init(feet: CGPoint, halfWidth: CGFloat, height: CGFloat) {
        self.feet = feet
        self.halfWidth = halfWidth
        self.height = height
    }

    var isStill: Bool { ledge != nil && walkTo == nil && hand == nil && abs(swing) < 0.004 && abs(swingSpeed) < 0.02 }
    var isHeld: Bool { hand != nil }
    var isAirborne: Bool { ledge == nil && hand == nil }

    mutating func grab(_ point: CGPoint) {
        (hand, ledge, walkTo, velocity) = (point, nil, nil, .zero)
    }

    mutating func release(_ thrown: CGVector) {
        hand = nil
        let speed = hypot(thrown.dx, thrown.dy), scale = speed > Self.fastest ? Self.fastest / speed : 1
        velocity = CGVector(dx: thrown.dx * scale, dy: thrown.dy * scale)
    }

    mutating func hop(_ speed: CGFloat = 520) {
        guard ledge != nil, hand == nil else { return }
        ledge = nil
        velocity = CGVector(dx: 0, dy: speed)
    }

    mutating func step(_ dt: TimeInterval, ground: Ground) -> Event? {
        // A late frame must not throw the body through a window edge.
        let dt = CGFloat(min(max(dt, 0), 0.05))
        var event: Event?
        if let hand {
            let pull = min(1, dt * 20), before = feet.x
            feet.x += (hand.x - feet.x) * pull
            feet.y += (hand.y - feet.y) * pull
            lean(toward: -(feet.x - before) / max(dt, 0.001) * 0.00055, dt)
        } else if let standing = ledge {
            lean(toward: 0, dt)
            if let target = walkTo { event = walk(to: target, on: standing, dt) }
        } else {
            event = fly(dt, ground)
        }
        feet.x = min(max(feet.x, ground.area.minX + halfWidth), ground.area.maxX - halfWidth)
        return event
    }

    /// Follows the window underneath, or starts to fall when it is gone. Returns true when something moved.
    mutating func follow(_ ground: Ground) -> Bool {
        guard let standing = ledge, hand == nil else { return false }
        guard let now = ground.current(standing, x: feet.x, height: height) else {
            (ledge, walkTo, velocity) = (nil, nil, .zero)
            return true
        }
        guard now != standing else { return false }
        if now.window != nil { feet.x += now.minX - standing.minX }
        feet.y = now.y
        ledge = now
        if let target = walkTo { walkTo = min(max(target, now.minX), now.maxX) }
        return true
    }

    private mutating func walk(to target: CGFloat, on ledge: Ledge, _ dt: CGFloat) -> Event? {
        let stride = walkSpeed * dt, distance = target - feet.x
        if abs(distance) <= stride {
            (feet.x, walkTo) = (target, nil)
            return .arrived
        }
        let next = feet.x + (distance > 0 ? stride : -stride)
        guard next >= ledge.minX, next <= ledge.maxX else {
            walkTo = nil
            return .arrived
        }
        feet.x = next
        return nil
    }

    private mutating func fly(_ dt: CGFloat, _ ground: Ground) -> Event? {
        velocity.dy -= Self.gravity * dt
        velocity.dx *= 1 - min(1, dt * 0.9)
        let from = feet.y
        feet.x += velocity.dx * dt
        feet.y += velocity.dy * dt
        lean(toward: max(-0.5, min(0.5, -velocity.dx * 0.0006)), dt)
        var event: Event?
        let left = ground.area.minX + halfWidth, right = ground.area.maxX - halfWidth
        if feet.x < left || feet.x > right {
            feet.x = min(max(feet.x, left), right)
            velocity.dx *= -0.45
            event = .bumped
        }
        if feet.y + height > ground.area.maxY, velocity.dy > 0 {
            velocity.dy *= -0.2
            feet.y = max(ground.floor.y, ground.area.maxY - height)
        }
        guard velocity.dy <= 0 else { return event }
        let below = ground.ledge(x: feet.x, below: from, height: height)
        guard feet.y <= below.y else { return event }
        let speed = -velocity.dy
        feet.y = below.y
        // One small bounce after a hard throw reads as weight; more would look like rubber.
        if speed > 1100 {
            velocity = CGVector(dx: velocity.dx * 0.5, dy: speed * 0.26)
            return .landed(speed: speed)
        }
        (ledge, velocity) = (below, .zero)
        return .landed(speed: speed)
    }

    private mutating func lean(toward target: CGFloat, _ dt: CGFloat) {
        swingSpeed += ((target - swing) * 170 - swingSpeed * 13) * dt
        swing = max(-0.6, min(0.6, swing + swingSpeed * dt))
        if target == 0, abs(swing) < 0.004, abs(swingSpeed) < 0.02 { (swing, swingSpeed) = (0, 0) }
    }
}
