import SwiftUI

/// Sand at the bottom of a tank. The first layer is on top.
public struct TankLayer: Equatable, Identifiable, Sendable {
    public var id: String
    public var percent: Double
    public var color: Color
    public init(id: String, percent: Double, color: Color) {
        self.id = id
        self.percent = percent
        self.color = color
    }
}

/// The big number. It turns dark where the water covers it.
public struct TankNumber: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        /// Centred on the water line and moving with it.
        case waterline
        /// Text baseline at this distance from the top.
        case fixed(CGFloat)
    }
    public var text: String
    public var unit: String
    public var size: CGFloat
    public var unitSize: CGFloat
    public var place: Place
    public init(_ text: String, unit: String = "", size: CGFloat, unitSize: CGFloat? = nil, place: Place = .waterline) {
        self.text = text
        self.unit = unit
        self.size = size
        self.unitSize = unitSize ?? max(13, (size * 0.27).rounded())
        self.place = place
    }
}

/// Icon plus reading in the bottom row.
public struct TankStatus: Equatable, Sendable {
    public var icon: IconName
    public var text: String
    public init(_ icon: IconName, _ text: String = "") {
        self.icon = icon
        self.text = text
    }
}

/// A float on the orange cord. Drag it, or focus it and use the arrow keys.
public struct TankFloat: Identifiable {
    public var id: String
    public var value: Double
    public var range: ClosedRange<Double>
    public var label: String
    public var suffix: String
    public var icon: IconName?
    public var size: CGSize
    public var fontSize: CGFloat
    public var onCommit: @MainActor (Double) async -> Void

    public init(
        id: String, value: Double, range: ClosedRange<Double>, label: String, suffix: String = "", icon: IconName? = nil,
        size: CGSize = CGSize(width: 42, height: 20), fontSize: CGFloat = 12, onCommit: @escaping @MainActor (Double) async -> Void
    ) {
        self.id = id
        self.value = value
        self.range = range
        self.label = label
        self.suffix = suffix
        self.icon = icon
        self.size = size
        self.fontSize = fontSize
        self.onCommit = onCommit
    }
}
