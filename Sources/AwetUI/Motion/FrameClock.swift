import AppKit
import QuartzCore

/// Something drawn frame by frame. `step` returns false once nothing moves any more.
@MainActor
public protocol FrameDriven: AnyObject {
    func step(_ dt: Double) -> Bool
}

/// One display link for the whole app. It exists only while something moves, so a still window costs nothing.
@MainActor
public final class FrameClock: NSObject {
    public static let shared = FrameClock()
    private struct Entry { weak var item: (any FrameDriven)? }
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    public var isRunning: Bool { link != nil }

    public func wake(_ item: any FrameDriven) {
        entries[ObjectIdentifier(item)] = Entry(item: item)
        guard link == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        // The surface is simulated at 60 steps a second; faster frames would only cost energy.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        last = 0
        self.link = link
    }

    public func rest(_ item: any FrameDriven) {
        entries[ObjectIdentifier(item)] = nil
        stopIfIdle()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 60 : min(0.05, link.timestamp - last)
        last = link.timestamp
        for (id, entry) in entries where entry.item?.step(dt) != true { entries[id] = nil }
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard entries.isEmpty else { return }
        link?.invalidate()
        link = nil
    }
}
