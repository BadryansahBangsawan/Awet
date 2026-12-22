import Foundation
import Observation

/// Everything that moves in one tank. Runs on `FrameClock` until all of it is still.
@MainActor
@Observable
final class TankMotion: FrameDriven {
    /// Changes on every drawn frame; the tank reads it to redraw.
    private(set) var frame = 0
    @ObservationIgnored private(set) var level = Spring1D(0, stiffness: 60, damping: 9)
    @ObservationIgnored private(set) var layers: [String: Spring1D] = [:]
    @ObservationIgnored private(set) var floats: [String: Spring1D] = [:]
    /// Sideways swing of the cord, in points.
    @ObservationIgnored private(set) var sway = Spring1D(0, stiffness: 90, damping: 5)
    @ObservationIgnored private(set) var surface = WaterSurface(columns: 96)
    /// Falling stream: 0...1 from the top to the water, for its lower and upper end.
    @ObservationIgnored private(set) var streamHead = 0.0
    @ObservationIgnored private(set) var streamTail = 0.0
    @ObservationIgnored private(set) var drift = 0.0
    @ObservationIgnored private var stir = 0.0
    @ObservationIgnored private var pouring = 0.0
    @ObservationIgnored private var leftover = 0.0
    @ObservationIgnored private var flows = false
    @ObservationIgnored private var started = false
    @ObservationIgnored var isStill = false

    /// Where the stream lands, 0...1.
    static let inlet = 0.187
    /// The stream ripples this long after a change, then rests: a moving picture all day would eat the battery it saves.
    static let pourTime = 6.0

    func update(level target: Double, layers new: [TankLayer], floats values: [(id: String, value: Double)], flows on: Bool) {
        let first = !started
        started = true
        if first {
            level = Spring1D(target, stiffness: 60, damping: 9)
        } else if target != level.target {
            surface.splash(at: on ? Self.inlet : 0.5, strength: min(6, max(-6, (level.target - target) * 0.7)))
            level.target = target
        }
        for layer in new {
            if layers[layer.id] == nil {
                layers[layer.id] = Spring1D(first ? layer.percent : 0, stiffness: 40, damping: 10)
            }
            layers[layer.id]?.target = layer.percent
        }
        for id in layers.keys where !new.contains(where: { $0.id == id }) { layers[id]?.target = 0 }
        for float in values {
            if floats[float.id] == nil { floats[float.id] = Spring1D(float.value, stiffness: 170, damping: 12) }
            floats[float.id]?.target = float.value
        }
        if on != flows || first {
            if on {
                streamTail = 0
                streamHead = first ? 1 : 0
                pouring = Self.pourTime
            }
            flows = on
        }
        wake()
    }

    func splash(at position: Double, strength: Double) {
        guard !isStill else { return }
        surface.splash(at: position, strength: strength)
        wake()
    }

    func stirAgain() {
        guard flows, !isStill else { return }
        pouring = max(pouring, 2)
        wake()
    }

    func swing(to offset: Double) {
        sway.target = offset
        wake()
    }

    func wake() {
        if isStill {
            settle()
            frame += 1
        } else {
            FrameClock.shared.wake(self)
        }
    }

    func settle() {
        level.settle()
        for id in layers.keys { layers[id]?.settle() }
        for id in floats.keys { floats[id]?.settle() }
        sway.target = 0
        sway.settle()
        surface.calm()
        streamHead = flows ? 1 : 0
        streamTail = 0
        pouring = 0
        stir = 0
        FrameClock.shared.rest(self)
    }

    func step(_ dt: Double) -> Bool {
        level.step(dt)
        for id in layers.keys { layers[id]?.step(dt) }
        for id in floats.keys { floats[id]?.step(dt) }
        sway.step(dt)
        stepStream(dt)
        leftover += dt
        while leftover >= 1.0 / 60 {
            leftover -= 1.0 / 60
            surface.tick()
        }
        let moving = !(level.isSettled && surface.isStill) || pouring > 0
        stir = moving ? min(1, stir + dt * 2) : max(0, stir - dt * 0.7)
        drift += dt * 1.3 * stir
        frame += 1
        let done = !moving && stir == 0 && sway.isSettled && streamIsStill
            && layers.values.allSatisfy(\.isSettled) && floats.values.allSatisfy(\.isSettled)
        if done { settle() }
        return !done
    }

    private var streamIsStill: Bool { flows ? streamHead >= 1 : streamHead == 0 }

    private func stepStream(_ dt: Double) {
        if flows {
            let before = streamHead
            streamHead = min(1, streamHead + dt / 0.3)
            if before < 1, streamHead >= 1 { surface.splash(at: Self.inlet, strength: 5) }
            pouring = max(0, pouring - dt)
            if pouring > 0, streamHead >= 1, Double.random(in: 0...1) < 24 * dt { surface.splash(at: Self.inlet, strength: 1.1) }
        } else if streamHead > 0 {
            streamTail = min(1, streamTail + dt / 0.3)
            pouring = 0
            if streamTail >= 1 {
                streamHead = 0
                streamTail = 0
            }
        }
    }
}
