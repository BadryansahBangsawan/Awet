import SwiftUI

/// A thing in a tank whose area is its size. The caller places it; `radius` is half its width.
public struct Bubble: View {
    private let kind: VesselKind
    private let color: Color
    private let radius: CGFloat
    private let value: String
    private let name: String
    private let opensOutside: Bool
    private let hint: String
    private let action: (() -> Void)?

    public init(
        _ kind: VesselKind, color: Color, radius: CGFloat, value: String = "", name: String, opensOutside: Bool = false,
        hint: String = "", action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.color = color
        self.radius = radius
        self.value = value
        self.name = name
        self.opensOutside = opensOutside
        self.hint = hint
        self.action = action
    }

    public var body: some View {
        let picture = BubblePicture(kind: kind, color: color, radius: radius, value: value, name: name, opensOutside: opensOutside)
        let title: String = value.isEmpty ? name : "\(name) \(value)"
        if let action {
            Button(action: action) { picture }
                .buttonStyle(AwetPress(radius: radius, hoverScale: 1.05))
                .tip(title, hint)
        } else {
            picture
                .tip(title, hint)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isImage)
        }
    }
}

private struct BubblePicture: View {
    let kind: VesselKind
    let color: Color
    let radius: CGFloat
    let value: String
    let name: String
    let opensOutside: Bool

    var body: some View {
        let d: CGFloat = radius * 2
        let object: CGFloat = (radius * (value.isEmpty ? 0.74 : 0.62)).rounded()
        let valueSize: CGFloat = radius > 90 ? 22 : radius > 70 ? 17 : 14
        ZStack(alignment: .topLeading) {
            Circle().fill(color)
            Circle().fill(Color.onTank.opacity(0.75)).frame(width: d * 0.12, height: d * 0.12).offset(x: d * 0.17, y: d * 0.14)
            if opensOutside { Icon(.arrowUpRight, size: 13, color: .onWater).offset(x: d * 0.7, y: d * 0.13) }
            VStack(spacing: 0) {
                Vessel(solid: kind, size: object, body: .onWater, detail: color).padding(.bottom, 6)
                if !value.isEmpty { Text(value).font(.awet(valueSize)) }
                if radius > 50 { Text(name).font(.awet(12)) }
            }
            .foregroundStyle(Color.onWater)
            .lineLimit(1)
            .frame(width: d, height: d)
        }
        .frame(width: d, height: d)
    }
}
