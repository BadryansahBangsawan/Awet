import SwiftUI

/// Places tiles of the design in the right column, and tells where each one is for the grains.
struct TileGrid {
    var area: CGSize
    var rows: Int
    var count: Int
    static let gap: CGFloat = 13
    static let columns = 3

    var tile: CGSize {
        let width = (area.width - Self.gap * 2) / 3
        let height = (area.height - Self.gap * CGFloat(rows - 1)) / CGFloat(rows)
        return CGSize(width: min(220, width.rounded(.down)), height: min(255, height.rounded(.down)))
    }

    /// Top left of a tile inside the column; the block of tiles is centred.
    func origin(_ index: Int) -> CGPoint {
        let size = tile
        let block = CGSize(
            width: size.width * 3 + Self.gap * 2, height: size.height * CGFloat(rows) + Self.gap * CGFloat(rows - 1))
        return CGPoint(
            x: ((area.width - block.width) / 2).rounded() + CGFloat(index % 3) * (size.width + Self.gap),
            y: ((area.height - block.height) / 2).rounded(.down) + CGFloat(index / 3) * (size.height + Self.gap))
    }
}

extension View {
    /// A short wiggle while an object empties.
    func shake(_ count: Int) -> some View { modifier(Shake(progress: CGFloat(count))).motion(.linear(duration: 0.4), value: count) }
}

private struct Shake: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content.offset(x: sin(progress * .pi * 6) * 2)
    }
}
