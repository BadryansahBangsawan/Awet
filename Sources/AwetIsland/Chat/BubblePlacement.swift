import CoreGraphics

/// Where the bubble and the chat field go. Screen coordinates, y grows upwards.
struct BubblePlacement: Equatable {
    enum Tail: Equatable {
        /// Tail at the bottom edge, this far from the left side.
        case down(CGFloat)
        case left, right
    }

    var frame: CGRect
    var tail: Tail

    /// Room for the tail.
    static let gap: CGFloat = 18
    static let margin: CGFloat = 12

    /// Above the head. When that would leave the screen or touch the island: beside the body, on the side with more room.
    /// `blocked` is the chat field; the bubble stays clear of it.
    static func bubble(_ size: CGSize, mascot: CGRect, area: CGRect, island: CGRect?, blocked: CGRect? = nil) -> BubblePlacement {
        let safe = area.insetBy(dx: margin, dy: margin)
        let x = clamp(mascot.midX - size.width / 2, safe.minX, safe.maxX - size.width)
        let above = CGRect(x: x, y: mascot.maxY + gap, width: size.width, height: size.height)
        let hitsIsland = island.map { $0.insetBy(dx: -margin, dy: -margin).intersects(above) } ?? false
        if above.maxY <= safe.maxY, !hitsIsland, !(blocked?.intersects(above) ?? false) {
            return BubblePlacement(frame: above, tail: .down(clamp(mascot.midX - x, 24, size.width - 24)))
        }
        let rightFirst = blocked.map { $0.midX < mascot.midX } ?? (safe.maxX - mascot.maxX > mascot.minX - safe.minX)
        for onRight in [rightFirst, !rightFirst] {
            let sideX = onRight ? mascot.maxX + gap : mascot.minX - gap - size.width
            guard sideX >= safe.minX, sideX + size.width <= safe.maxX else { continue }
            var top = clamp(mascot.midY + mascot.height * 0.1 + size.height / 2, safe.minY + size.height, safe.maxY)
            if let blocked, blocked.minX < sideX + size.width, blocked.maxX > sideX { top = max(top, blocked.maxY + gap + size.height) }
            if let island, island.minX < sideX + size.width, island.maxX > sideX { top = min(top, island.minY - margin) }
            let frame = CGRect(x: sideX, y: top - size.height, width: size.width, height: size.height)
            guard frame.minY >= safe.minY, frame.maxY <= safe.maxY, !(blocked?.intersects(frame) ?? false) else { continue }
            return BubblePlacement(frame: frame, tail: onRight ? .left : .right)
        }
        let y = clamp(above.minY, safe.minY, min(safe.maxY, (island?.minY ?? .infinity) - margin) - size.height)
        return BubblePlacement(
            frame: CGRect(x: x, y: y, width: size.width, height: size.height), tail: .down(clamp(mascot.midX - x, 24, size.width - 24)))
    }

    /// Beside the feet, on the side with more room, so typing never hides the mascot or its bubble.
    static func field(_ size: CGSize, mascot: CGRect, area: CGRect) -> CGRect {
        let safe = area.insetBy(dx: margin, dy: margin)
        let onRight = safe.maxX - mascot.maxX >= mascot.minX - safe.minX
        let wanted = onRight ? mascot.maxX + gap : mascot.minX - gap - size.width
        let y = clamp(mascot.minY + 4, safe.minY, safe.maxY - size.height)
        if wanted >= safe.minX, wanted + size.width <= safe.maxX {
            return CGRect(x: wanted, y: y, width: size.width, height: size.height)
        }
        let under = mascot.minY - gap - size.height
        return CGRect(
            x: clamp(mascot.midX - size.width / 2, safe.minX, safe.maxX - size.width),
            y: under >= safe.minY ? under : clamp(mascot.maxY + gap, safe.minY, safe.maxY - size.height),
            width: size.width, height: size.height)
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, max(low, high))) }
}
