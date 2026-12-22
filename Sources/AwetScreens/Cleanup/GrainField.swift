import AwetUI
import Observation
import SwiftUI

/// Falling and flying sand grains. Runs on the frame clock only while a grain is alive.
@MainActor
@Observable
final class GrainField: FrameDriven {
    struct Grain {
        var x, y, vx, vy, radius, age, life: Double
        var color: Color
    }

    private(set) var frame = 0
    @ObservationIgnored private(set) var grains: [Grain] = []
    @ObservationIgnored var isStill = false
    private static let gravity = 620.0

    /// Sand dropping out of the bottom of an object.
    func pour(at point: CGPoint, width: Double, color: Color, count: Int = 26) {
        add(count) {
            Grain(
                x: point.x + .random(in: -width / 2...width / 2), y: point.y + .random(in: -4...4), vx: .random(in: -30...30),
                vy: .random(in: 0...60), radius: .random(in: 1.4...3.6), age: 0, life: .random(in: 0.3...0.55), color: color)
        }
    }

    /// A share of sand arcing from one place to another.
    func send(from: CGPoint, to: CGPoint, color: Color, count: Int = 14) {
        add(count) {
            let time = Double.random(in: 0.34...0.5)
            let x = from.x + .random(in: -14...14), y = from.y + .random(in: -8...8)
            return Grain(
                x: x, y: y, vx: (to.x + .random(in: -40...40) - x) / time,
                vy: (to.y - y - Self.gravity * time * time / 2) / time, radius: .random(in: 1.8...3.4), age: 0, life: time,
                color: color)
        }
    }

    /// A bubble bursting.
    func burst(at point: CGPoint, radius: Double, color: Color, count: Int = 30) {
        add(count) {
            let angle = Double.random(in: 0...(2 * .pi)), reach = Double.random(in: 0.5...1) * radius
            return Grain(
                x: point.x + cos(angle) * reach, y: point.y + sin(angle) * reach, vx: cos(angle) * .random(in: 60...220),
                vy: sin(angle) * .random(in: 60...220) - 120, radius: .random(in: 2...4.5), age: 0, life: .random(in: 0.4...0.7),
                color: color)
        }
    }

    private func add(_ count: Int, _ make: () -> Grain) {
        guard !isStill else { return }
        for _ in 0..<count { grains.append(make()) }
        FrameClock.shared.wake(self)
    }

    func step(_ dt: Double) -> Bool {
        for i in grains.indices {
            grains[i].age += dt
            grains[i].vy += Self.gravity * dt
            grains[i].x += grains[i].vx * dt
            grains[i].y += grains[i].vy * dt
        }
        grains.removeAll { $0.age >= $0.life }
        frame += 1
        return !grains.isEmpty
    }
}

struct GrainLayer: View {
    let field: GrainField
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        let _ = field.frame
        // The drawing captures the grains themselves: a closure that only holds the field looks unchanged
        // to SwiftUI, which then leaves the last frame on screen.
        Canvas { [grains = field.grains] context, _ in
            for grain in grains {
                var faded = context
                faded.opacity = 1 - max(0, grain.age / grain.life - 0.6) * 2.5
                let box = CGRect(x: grain.x - grain.radius, y: grain.y - grain.radius, width: grain.radius * 2, height: grain.radius * 2)
                faded.fill(Path(ellipseIn: box), with: .color(grain.color))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { field.isStill = isStill }
        .onChange(of: isStill) { field.isStill = isStill }
    }
}

/// A number that counts to its new value instead of jumping.
@MainActor
@Observable
final class Counter: FrameDriven {
    private(set) var value: Double = 0
    @ObservationIgnored private var spring = Spring1D(0, stiffness: 90, damping: 19)
    @ObservationIgnored private var started = false

    func set(_ target: Double, still: Bool) {
        if !started || still {
            started = true
            spring = Spring1D(target, stiffness: 90, damping: 19)
            value = target
            FrameClock.shared.rest(self)
        } else if target != spring.target {
            spring.target = target
            FrameClock.shared.wake(self)
        }
    }

    func step(_ dt: Double) -> Bool {
        spring.step(dt)
        // Bytes are huge numbers: stop once the difference is too small to be printed, or the count never rests.
        if spring.isSettled || abs(spring.value - spring.target) < 500_000 { spring.settle() }
        value = max(0, spring.value)
        return !spring.isSettled
    }
}
