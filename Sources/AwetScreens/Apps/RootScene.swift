import AwetUI
import Foundation
import Observation

/// Time of everything that moves in the soil. The numbers follow the motion reference.
@MainActor
@Observable
final class RootScene: FrameDriven {
    enum Mode: Equatable { case scanning, growing, resting, straining, pulling, pulled }
    struct Grain {
        var position: CGPoint
        var velocity: CGVector
        var radius: CGFloat
        var age: Double = 0
        /// Index of the soil layer whose colour it has.
        var layer: Int
    }

    /// Changes on every drawn frame; the view reads it to redraw.
    private(set) var frame = 0
    @ObservationIgnored private(set) var mode = Mode.scanning
    /// Seconds in the current mode.
    @ObservationIgnored private(set) var time = 0.0
    @ObservationIgnored private(set) var grains: [Grain] = []
    @ObservationIgnored private var slack: [String: Spring1D] = [:]
    @ObservationIgnored var isStill = false

    static let growTime = 3.6
    static let pullTime = 2.6

    func enter(_ new: Mode) {
        guard new != mode || new == .scanning else { return }
        mode = new
        time = 0
        grains = []
        wake()
    }

    /// Sets the end state at once, for a screen that is shown again.
    func jump(to new: Mode) {
        mode = new
        time = 100
        grains = []
        for id in slack.keys { slack[id]?.settle() }
        frame += 1
    }

    func setSlack(_ id: String, _ loose: Bool, animated: Bool = true) {
        let target: Double = loose ? 1 : 0
        if slack[id] == nil || !animated {
            slack[id] = Spring1D(target, stiffness: 120, damping: 9)
            frame += 1
            return
        }
        guard slack[id]?.target != target else { return }
        slack[id]?.target = target
        wake()
    }

    func wake() {
        if isStill {
            settle()
        } else {
            FrameClock.shared.wake(self)
        }
    }

    /// Stops everything where it would end.
    func settle() {
        if mode == .growing { mode = .resting }
        if mode == .pulling { mode = .pulled }
        if mode != .scanning && mode != .straining { time = 100 }
        grains = []
        for id in slack.keys { slack[id]?.settle() }
        frame += 1
        FrameClock.shared.rest(self)
    }

    func step(_ dt: Double) -> Bool {
        time += dt
        switch mode {
        case .growing where time > Self.growTime: mode = .resting
        case .pulling where time > Self.pullTime: mode = .pulled
        default: break
        }
        for id in slack.keys { slack[id]?.step(dt) }
        for i in grains.indices {
            grains[i].age += dt
            grains[i].velocity.dy += 620 * dt
            grains[i].position.x += grains[i].velocity.dx * dt
            grains[i].position.y += grains[i].velocity.dy * dt
        }
        grains.removeAll { $0.age > 0.9 }
        frame += 1
        let moving = mode == .scanning || mode == .straining || mode == .growing || mode == .pulling
        return moving || !grains.isEmpty || !slack.values.allSatisfy(\.isSettled)
    }

    /// Soil that comes loose at a spot.
    func spill(at point: CGPoint, count: Int, width: CGFloat, layer: Int) {
        guard !isStill, grains.count < 160 else { return }
        for _ in 0..<count {
            grains.append(
                Grain(
                    position: CGPoint(x: point.x + .random(in: -width / 2...width / 2), y: point.y),
                    velocity: CGVector(dx: .random(in: -45...45), dy: .random(in: -10...40)),
                    radius: .random(in: 1.4...3.6), layer: layer))
        }
    }

    // MARK: Curves

    private static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
    private static func easeIn(_ x: Double) -> Double { pow(clamp(x), 3) }

    private func growStart(_ layer: Int, _ column: Int) -> Double { 0.25 + Double(layer) * 0.55 + Double(column % 4) * 0.12 }

    /// 0...1 length of a root.
    func growth(layer: Int, column: Int) -> Double {
        switch mode {
        case .scanning: 0
        case .growing: Self.easeOut((time - growStart(layer, column)) / 0.7)
        default: 1
        }
    }

    /// 0...1 size of the finding at the tip of a root.
    func appearance(layer: Int, column: Int) -> Double {
        switch mode {
        case .scanning: 0
        case .growing: Self.easeOut((time - growStart(layer, column) - 0.4) / 0.45)
        default: 1
        }
    }

    /// The wobble a fresh root has left, its own for every root.
    func sway(layer: Int, column: Int) -> Double {
        switch mode {
        case .growing:
            let after = time - growStart(layer, column) - 0.6
            guard after > 0 else { return 0 }
            return 11 * exp(-2.6 * after) * sin(after * (10 + Double(column) * 2.3 + Double(layer)))
        case .straining: return 3 * sin(time * 14 + Double(column * 2 + layer))
        default: return 0
        }
    }

    func slack(_ id: String) -> Double { slack[id]?.value ?? 0 }

    /// 0...1 how far a removed root is out. The bottom layer goes first.
    func pull(layer: Int) -> Double {
        switch mode {
        case .pulling: Self.easeIn((time - 0.15 - Double(2 - layer) * 0.16) / 0.95)
        case .pulled: 1
        default: 0
        }
    }

    /// Height the jar went up.
    var lift: Double {
        switch mode {
        case .pulling: Self.easeIn((time - 0.9) / 0.9) * 460
        case .pulled: 460
        default: 0
        }
    }

    /// Sideways shake of the jar while it is being pulled.
    var wiggle: Double {
        switch mode {
        case .straining: 1.5 * sin(time * 40)
        case .pulling where time < 1.5: 2 * sin(time * 50) * (1 - time / 1.5)
        default: 0
        }
    }

    /// Height of the bulge the roots leave in the soil.
    var heave: Double {
        mode == .pulling ? 14 * max(0, sin(min(1, time / 1.4) * .pi)) : 0
    }

    /// 0...1 entrance of the number after a removal.
    var tally: Double {
        switch mode {
        case .pulling: Self.easeOut((time - 1.9) / 0.5)
        default: 1
        }
    }

    /// The small roots that search the soil while the plan is read.
    func probe(_ i: Int) -> Double { 0.55 + 0.45 * sin(time * (2.1 + Double(i) * 0.37) + Double(i) * 1.9) }
}
