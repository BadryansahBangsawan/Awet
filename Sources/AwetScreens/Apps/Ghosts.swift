import AppKit
import AwetUI
import Observation
import SwiftUI

/// Ghosts of the leftovers: the one in the tank bobs, and each thrown away lets one drift up.
@MainActor
@Observable
final class GhostScene: FrameDriven {
    struct Ghost {
        var origin: CGPoint
        var delay: Double
        var age = 0.0
    }
    private(set) var frame = 0
    @ObservationIgnored private(set) var ghosts: [Ghost] = []
    @ObservationIgnored private var bobTime = 10.0
    @ObservationIgnored var isStill = false

    static let life = 1.4

    /// A short bounce that dies away.
    var bob: Double { bobTime >= 2.4 ? 0 : -9 * exp(-1.6 * bobTime) * sin(bobTime * 7) }

    func greet() {
        guard !isStill else { return }
        bobTime = 0
        FrameClock.shared.wake(self)
    }

    func release(from points: [CGPoint]) {
        guard !isStill else { return }
        ghosts += points.enumerated().map { Ghost(origin: $1, delay: Double($0) * 0.09) }
        bobTime = 0
        FrameClock.shared.wake(self)
    }

    func settle() {
        ghosts = []
        bobTime = 10
        frame += 1
        FrameClock.shared.rest(self)
    }

    func step(_ dt: Double) -> Bool {
        bobTime += dt
        for i in ghosts.indices {
            if ghosts[i].delay > 0 { ghosts[i].delay -= dt } else { ghosts[i].age += dt }
        }
        ghosts.removeAll { $0.age >= Self.life }
        frame += 1
        return bobTime < 2.4 || !ghosts.isEmpty
    }
}

struct GhostLayer: View {
    let scene: GhostScene

    var body: some View {
        let _ = scene.frame
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(scene.ghosts.enumerated()), id: \.offset) { index, ghost in
                let p = ghost.age / GhostScene.life
                Icon(.ghost, size: 30, color: .ink2)
                    .scaleEffect(0.7 + p * 0.6)
                    .opacity(ghost.age > 0 ? min(1, p * 5) * (1 - p) : 0)
                    .position(
                        x: ghost.origin.x + sin(ghost.age * 5 + Double(index)) * 12, y: ghost.origin.y - p * 130)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The removed app floats in a jar with its icon; when macOS no longer has one, its ghost does.
struct LeftoverJar: View {
    let bundleID: String?
    let level: Double

    var body: some View {
        if let bundleID, NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
            Jar(bundleID: bundleID, size: 118, level: level, color: .sand2)
        } else {
            Vessel(.toples, size: 118, level: level, color: .sand2)
                .overlay { Icon(.ghost, size: 46, color: .onWater).offset(y: 5) }
        }
    }
}
