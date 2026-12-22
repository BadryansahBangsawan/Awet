import CoreGraphics
import Foundation

/// What a relaxed mascot does next. Pure: chance and time come from outside.
struct MascotBrain {
    enum Act: Equatable {
        case stand, sit, nap, wave
        case walk(to: CGFloat)
        case hop
    }

    struct Scene {
        /// Seconds since the user last moved the pointer.
        var idle: TimeInterval
        var ledge: Ledge
        var x: CGFloat
        var halfWidth: CGFloat
        var reduceMotion: Bool
    }

    /// Asleep once the user is away for this long.
    static let away: TimeInterval = 180

    private(set) var act: Act = .stand
    private(set) var nextAt: TimeInterval = 0

    mutating func set(_ act: Act, until: TimeInterval) { (self.act, nextAt) = (act, until) }

    /// `roll` and `place` are chance, 0..<1.
    mutating func decide(now: TimeInterval, scene: Scene, roll: Double, place: Double) -> Act? {
        if act == .nap, scene.idle < 2 {
            set(.wave, until: now + 2.4)
            return act
        }
        guard now >= nextAt else { return nil }
        if scene.idle >= Self.away || scene.reduceMotion {
            let calm: Act = scene.idle >= Self.away ? .nap : .stand
            let changed = calm != act
            set(calm, until: now + 30)
            return changed ? calm : nil
        }
        if act != .stand {
            set(.stand, until: now + 5 + place * 9)
            return act
        }
        switch roll {
        case ..<0.5:
            let left = scene.ledge.minX + scene.halfWidth, right = scene.ledge.maxX - scene.halfWidth
            guard right > left else { return rest(now) }
            // Short strolls: far enough to be alive, near enough to be found again.
            let target = min(max(scene.x + CGFloat(place * 2 - 1) * 320, left), right)
            guard abs(target - scene.x) > 30 else { return rest(now) }
            set(.walk(to: target), until: now + 20)
        case ..<0.72: set(.sit, until: now + 7 + place * 6)
        case ..<0.86: set(.wave, until: now + 2.4)
        case ..<0.93: set(.nap, until: now + 12)
        default: set(.hop, until: now + 1.5)
        }
        return act
    }

    private mutating func rest(_ now: TimeInterval) -> Act {
        set(.sit, until: now + 6)
        return act
    }

    mutating func arrived(at now: TimeInterval) { set(.stand, until: now + 4) }
}
