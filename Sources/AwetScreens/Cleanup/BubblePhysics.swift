import AwetUI
import CoreGraphics
import Foundation
import Observation

/// The bubbles of "Peta ruang": area equals size, they push each other and rest when still.
@MainActor
@Observable
final class BubblePhysics: FrameDriven {
    struct Body: Identifiable {
        var id: String
        var radius: Double
        var x, y: Double
        var vx = 0.0, vy = 0.0
        /// 0...1, for growing out of a burst and shrinking back.
        var grow: Spring1D
    }

    private(set) var frame = 0
    @ObservationIgnored private(set) var bodies: [Body] = []
    @ObservationIgnored private(set) var surface = WaterSurface(columns: 96)
    @ObservationIgnored private(set) var size = CGSize.zero
    @ObservationIgnored private var held: (id: String, point: CGPoint)?
    /// Seconds left before everything is forced to rest, so it never costs energy forever.
    @ObservationIgnored private var awake = 0.0

    /// The water line, from the top of the tank.
    static let waterTop = 34.0
    private static let gap = 7.0

    /// Radii so that area equals size and the bubbles fill a bit over half of the water.
    static func radii(_ bytes: [Int64], in size: CGSize) -> [Double] {
        let total = Double(bytes.reduce(0, +))
        guard total > 0 else { return bytes.map { _ in 26 } }
        let water = size.width * (size.height - waterTop)
        let largest = max(26, min(size.width, size.height - waterTop) / 2 - 10)
        return bytes.map { min(largest, max(26, (0.538 * water * Double($0) / total / .pi).squareRoot().rounded())) }
    }

    /// The packing of the approved design: several starting spirals, the one with the least overlap wins.
    static func pack(_ radii: [Double], in size: CGSize) -> [CGPoint] {
        let w = size.width, h = size.height, top = waterTop + 2
        let trials = radii.count > 8 ? 12 : 40, rounds = radii.count > 8 ? 800 : 1500
        var best = Double.infinity, kept: [CGPoint] = []
        for trial in 0..<trials {
            var p = radii.indices.map { i -> CGPoint in
                let q = Double(i) * 2.4 + Double(trial) * 0.37
                return CGPoint(
                    x: w * (0.5 + (0.2 + Double(trial % 5) * 0.06) * cos(q)), y: (top + h) / 2 + (h - top) * 0.25 * sin(q))
            }
            for _ in 0..<rounds {
                for i in p.indices {
                    p[i].x += (w / 2 - p[i].x) * 0.0006
                    p[i].y += ((top + h) / 2 - p[i].y) * 0.0006
                }
                for i in p.indices {
                    for j in p.indices.dropFirst(i + 1) {
                        let dx = p[j].x - p[i].x, dy = p[j].y - p[i].y, d = max(0.1, hypot(dx, dy))
                        let overlap = radii[i] + radii[j] + gap - d
                        guard overlap > 0 else { continue }
                        let q = radii[j] / (radii[i] + radii[j])
                        p[i].x -= dx / d * overlap * q
                        p[i].y -= dy / d * overlap * q
                        p[j].x += dx / d * overlap * (1 - q)
                        p[j].y += dy / d * overlap * (1 - q)
                    }
                }
                for i in p.indices {
                    p[i].x = max(radii[i] + 9, min(w - radii[i] - 9, p[i].x))
                    p[i].y = max(top + radii[i] + 5, min(h - radii[i] - 9, p[i].y))
                }
            }
            var worst = 0.0
            for i in p.indices {
                for j in p.indices.dropFirst(i + 1) {
                    worst = max(worst, radii[i] + radii[j] - hypot(p[i].x - p[j].x, p[i].y - p[j].y))
                }
            }
            if worst < best {
                best = worst
                kept = p
            }
        }
        return kept
    }

    /// New contents. With `origin` they grow out of that point and push each other into place.
    func load(_ items: [(id: String, bytes: Int64)], in size: CGSize, from origin: CGPoint? = nil) {
        self.size = size
        held = nil
        let radii = Self.radii(items.map(\.bytes), in: size)
        let spots = Self.pack(radii, in: size)
        bodies = zip(items.indices, items).map { i, item in
            var grow = Spring1D(origin == nil ? 1 : 0, stiffness: 70, damping: 9)
            grow.target = 1
            var body = Body(id: item.id, radius: radii[i], x: spots[i].x, y: spots[i].y, grow: grow)
            if let origin {
                body.x = origin.x + cos(Double(i) * 2.4) * 8
                body.y = origin.y + sin(Double(i) * 2.4) * 8
                body.vx = (spots[i].x - origin.x) * 2.4
                body.vy = (spots[i].y - origin.y) * 2.4
            }
            return body
        }
        if origin == nil {
            surface.calm()
            FrameClock.shared.rest(self)
            frame += 1
        } else {
            wake()
        }
    }

    func body(_ id: String) -> Body? { bodies.first { $0.id == id } }

    /// Removes a burst bubble and ripples the water above it.
    func burst(_ id: String) {
        if let b = body(id) { surface.splash(at: b.x / max(1, size.width), strength: 9) }
        bodies.removeAll { $0.id == id }
        wake()
    }

    func drag(_ id: String, to point: CGPoint) {
        held = (id, point)
        wake()
    }

    func release() {
        held = nil
        wake()
    }

    /// A small push away from the pointer.
    func nudge(_ id: String, from point: CGPoint) {
        guard held == nil, let i = bodies.firstIndex(where: { $0.id == id }) else { return }
        let dx = bodies[i].x - point.x, dy = bodies[i].y - point.y, d = max(1, hypot(dx, dy))
        bodies[i].vx += dx / d * 55
        bodies[i].vy += dy / d * 55
        wake()
    }

    private func wake() {
        awake = 5
        FrameClock.shared.wake(self)
    }

    func step(_ dt: Double) -> Bool {
        awake -= dt
        advance(dt)
        surface.tick()
        frame += 1
        let moving = held != nil || bodies.contains { hypot($0.vx, $0.vy) > 4 || !$0.grow.isSettled } || !surface.isStill
        if moving && (awake > 0 || held != nil) { return true }
        for i in bodies.indices {
            bodies[i].grow.settle()
            bodies[i].vx = 0
            bodies[i].vy = 0
        }
        surface.calm()
        return false
    }

    /// One step of the physics, without the clock.
    func advance(_ dt: Double) {
        let w = size.width, h = size.height, top = Self.waterTop
        let damping = pow(0.95, dt * 60)
        for i in bodies.indices {
            bodies[i].grow.step(dt)
            if held?.id == bodies[i].id, let target = held?.point {
                bodies[i].vx = (target.x - bodies[i].x) * 9
                bodies[i].vy = (target.y - bodies[i].y) * 9
            } else {
                bodies[i].vx += (w / 2 - bodies[i].x) * 0.35 * dt
                bodies[i].vy += ((top + h) / 2 - bodies[i].y) * 0.5 * dt
                bodies[i].vx *= damping
                bodies[i].vy *= damping
            }
            bodies[i].x += bodies[i].vx * dt
            bodies[i].y += bodies[i].vy * dt
        }
        for _ in 0..<6 {
            for i in bodies.indices {
                for j in bodies.indices.dropFirst(i + 1) { separate(i, j) }
            }
            for i in bodies.indices { keepInside(i) }
        }
    }

    private func separate(_ i: Int, _ j: Int) {
        var a = bodies[i], b = bodies[j]
        let dx = b.x - a.x, dy = b.y - a.y, d = max(0.1, hypot(dx, dy))
        let overlap = a.radius * a.grow.value + b.radius * b.grow.value + Self.gap - d
        guard overlap > 0 else { return }
        // The smaller one gives way more; a held one does not give way at all.
        let k = held?.id == a.id ? 0 : held?.id == b.id ? 1 : b.radius / (a.radius + b.radius)
        let nx = dx / d, ny = dy / d
        a.x -= nx * overlap * k
        a.y -= ny * overlap * k
        b.x += nx * overlap * (1 - k)
        b.y += ny * overlap * (1 - k)
        let closing = (b.vx - a.vx) * nx + (b.vy - a.vy) * ny
        if closing < 0 {
            a.vx += nx * closing * k
            a.vy += ny * closing * k
            b.vx -= nx * closing * (1 - k)
            b.vy -= ny * closing * (1 - k)
        }
        bodies[i] = a
        bodies[j] = b
    }

    private func keepInside(_ i: Int) {
        var b = bodies[i]
        let r = b.radius * max(0, b.grow.value) + 6
        let w = size.width, h = size.height, top = Self.waterTop
        if b.x < r { b.x = r; b.vx *= -0.4 }
        if b.x > w - r { b.x = w - r; b.vx *= -0.4 }
        if b.y < top + r {
            if b.vy < -30 { surface.splash(at: b.x / max(1, w), strength: min(6, -b.vy * 0.03)) }
            b.y = top + r
            b.vy *= -0.3
        }
        if b.y > h - r { b.y = h - r; b.vy *= -0.4 }
        bodies[i] = b
    }
}
