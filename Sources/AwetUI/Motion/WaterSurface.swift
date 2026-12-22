/// A row of water columns joined by springs. A push at one spot travels outwards and dies away.
public struct WaterSurface: Sendable, Equatable {
    public private(set) var height: [Double]
    private var speed: [Double]

    public init(columns: Int) {
        height = Array(repeating: 0, count: max(2, columns))
        speed = height
    }

    /// A quarter of a point cannot be seen; waiting for less keeps the display busy for seconds.
    public var isStill: Bool {
        !height.contains { abs($0) > 0.25 } && !speed.contains { abs($0) > 0.1 }
    }

    /// `position` 0...1 across the tank. Positive strength pushes the water down.
    public mutating func splash(at position: Double, strength: Double) {
        let centre = Int((min(1, max(0, position)) * Double(height.count - 1)).rounded())
        for j in -3...3 where height.indices.contains(centre + j) {
            speed[centre + j] += strength * (1 - Double(abs(j)) / 4)
        }
    }

    /// One sixtieth of a second.
    public mutating func tick() {
        let n = height.count
        for _ in 0..<2 {
            for i in 0..<n {
                let left = height[max(0, i - 1)], right = height[min(n - 1, i + 1)]
                speed[i] = (speed[i] + (left + right - 2 * height[i]) * 0.22 - height[i] * 0.006) * 0.988
            }
            for i in 0..<n { height[i] += speed[i] }
        }
    }

    public mutating func calm() {
        for i in height.indices {
            height[i] = 0
            speed[i] = 0
        }
    }

    public func value(at position: Double) -> Double {
        let x = min(1, max(0, position)) * Double(height.count - 1)
        let i = Int(x), f = x - Double(i)
        return height[i] * (1 - f) + height[min(height.count - 1, i + 1)] * f
    }
}
