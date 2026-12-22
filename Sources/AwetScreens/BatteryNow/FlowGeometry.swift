import CoreGraphics

/// Positions of the power flow, from the design. `compact` is the menu bar size.
struct FlowGeometry: Equatable {
    let width: CGFloat
    let compact: Bool

    var object: CGFloat { compact ? 50 : 92 }
    var edge: CGFloat { compact ? 6 : 18 }
    var adapterX: CGFloat { edge }
    var batteryX: CGFloat { width - edge - (compact ? 38 : 72) - object }
    var macX: CGFloat { ((adapterX + batteryX) / 2).rounded() }
    var pipeY: CGFloat { (object * 0.6).rounded() }
    var pipeHeight: CGFloat { compact ? 8 : 16 }
    var pipeGap: CGFloat { compact ? 5 : 9 }
    var valve: CGFloat { compact ? 16 : 28 }
    var height: CGFloat { object + (compact ? 22 : 34) }
    var shelfInset: CGFloat { compact ? 4 : 14 }
    var fullButton: CGRect {
        compact
            ? CGRect(x: batteryX + object + 6, y: 2, width: 32, height: 44)
            : CGRect(x: batteryX + object + 26, y: 4, width: 46, height: 66)
    }

    /// Left and right end of pipe 0 (adapter to Mac) or 1 (Mac to battery).
    func pipe(_ i: Int) -> ClosedRange<CGFloat> {
        let from = (i == 0 ? adapterX : macX) + object + pipeGap
        return from...((i == 0 ? macX : batteryX) - pipeGap)
    }
    func valveCentre(_ i: Int) -> CGPoint {
        CGPoint(x: (pipe(i).lowerBound + pipe(i).upperBound) / 2, y: pipeY)
    }
}
