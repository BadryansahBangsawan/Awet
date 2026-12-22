import SwiftUI

/// A tube: water rises and lifts the orange ball.
public struct TubeSwitch: View {
    private let isOn: Bool
    private let label: String
    private let onChange: (Bool) -> Void

    public init(isOn: Bool, label: String, onChange: @escaping (Bool) -> Void) {
        self.isOn = isOn
        self.label = label
        self.onChange = onChange
    }

    public var body: some View {
        Button { onChange(!isOn) } label: {
            ZStack(alignment: .top) {
                Color.idle
                Color.water
                    .offset(y: isOn ? 11 : 44)
                Circle()
                    .fill(isOn ? Color.float : Color.ink2)
                    .frame(width: 16, height: 16)
                    .offset(y: isOn ? 3 : 23)
            }
            .frame(width: 22, height: 42)
            .clipShape(Capsule(style: .circular))
        }
        .buttonStyle(AwetPress(radius: 11, hoverScale: 1.06))
        .motion(Motion.slide, value: isOn)
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { isOn }, set: { onChange($0) }))
        }
    }
}

/// The 18 pt check box. The mark draws itself.
public struct Tick: View {
    private let isOn: Bool
    private let label: String
    private let color: Color?
    private let onChange: (Bool) -> Void

    /// `outline` overrides the empty box colour, for ticks on sand.
    public init(isOn: Bool, label: String, outline: Color? = nil, onChange: @escaping (Bool) -> Void) {
        self.isOn = isOn
        self.label = label
        color = outline
        self.onChange = onChange
    }

    public var body: some View {
        Button { onChange(!isOn) } label: {
            TickMark(isOn: isOn, outline: color)
                .padding(6)
        }
        .buttonStyle(AwetPress(radius: 8, hoverScale: 1.12))
        .padding(-6)
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { isOn }, set: { onChange($0) })).toggleStyle(.checkbox)
        }
    }
}

/// The mark alone, for a tile that is itself the button.
public struct TickMark: View {
    private let isOn: Bool
    private let outline: Color?
    public init(isOn: Bool, outline: Color? = nil) {
        self.isOn = isOn
        self.outline = outline
    }
    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .circular)
                .strokeBorder(outline ?? .ink2, lineWidth: 1.5)
                .opacity(isOn ? 0 : 1)
            RoundedRectangle(cornerRadius: 5, style: .circular)
                .fill(Color.primaryFill)
                .scaleEffect(isOn ? 1 : 0.4)
                .opacity(isOn ? 1 : 0)
            IconShape(name: .check)
                .trim(from: 0, to: isOn ? 1 : 0)
                .stroke(Color.primaryIcon, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .frame(width: 12, height: 12)
        }
        .frame(width: 18, height: 18)
        .motion(Motion.snap, value: isOn)
        .accessibilityHidden(true)
    }
}
