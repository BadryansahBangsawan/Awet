import SwiftUI

/// The tank: water, sand, a stream, a number and floats. Fills the frame it is given.
///
///     Tank(level: 64, label: "Baterai", number: TankNumber("64", size: 92), status: [TankStatus(.zap, "80%")],
///          flows: true, showsScale: true, floats: [...])
///         .frame(width: 684, height: 206)
public struct Tank: View {
    private let level: Double
    private let label: String
    private let spoken: String
    private let number: TankNumber?
    private let status: [TankStatus]
    private let layers: [TankLayer]
    private let flows: Bool
    private let showsScale: Bool
    private let floats: [TankFloat]
    private let floatInset: CGFloat
    private let water: Color
    private let action: (() -> Void)?

    @State private var motion = TankMotion()
    /// Values under the finger or on their way to the service.
    @State private var pending: [String: Double] = [:]
    @State private var pointer: CGPoint?
    @State private var knownLayers: [TankLayer] = []
    @FocusState private var focused: Bool
    @Environment(\.isStill) private var isStill: Bool

    /// - Parameters:
    ///   - label: name for VoiceOver. `spoken` is its value; the number and status are read when it is empty.
    ///   - floatInset: distance of the cord from the right edge.
    ///   - action: makes the whole tank a button.
    public init(
        level: Double, label: String, spoken: String = "", number: TankNumber? = nil, status: [TankStatus] = [],
        layers: [TankLayer] = [], flows: Bool = false, showsScale: Bool = false, floats: [TankFloat] = [],
        floatInset: CGFloat = 44, water: Color = .water, action: (() -> Void)? = nil
    ) {
        self.level = min(100, max(0, level))
        self.label = label
        self.spoken = spoken
        self.number = number
        self.status = status
        self.layers = layers
        self.flows = flows
        self.showsScale = showsScale
        self.floats = floats
        self.floatInset = floatInset
        self.water = water
        self.action = action
    }

    public var body: some View {
        GeometryReader { proxy in content(proxy.size) }
            .background(Color.tank)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
            .overlay { FocusRing(visible: focused, radius: Metrics.tankRadius) }
            .onAppear { motion.isStill = isStill; sync() }
            .onDisappear { motion.settle() }
            .onChange(of: isStill) { motion.isStill = isStill; motion.wake() }
            .onChange(of: level) { sync() }
            .onChange(of: layers) { sync() }
            .onChange(of: flows) { sync() }
            .onChange(of: floats.map(\.value)) { sync() }
    }

    private func content(_ size: CGSize) -> some View {
        let _ = motion.frame
        let spots = floatSpots(size)
        let drawing = TankDrawing(
            size: size, motion: motion, layers: knownLayers.isEmpty ? layers : knownLayers, number: number, status: status,
            showsScale: showsScale, cordX: floats.isEmpty ? nil : size.width - floatInset - 0.25, cordEnd: spots.last?.y ?? 0,
            waterColor: water)
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in drawing.draw(in: context) }
                .contentShape(Rectangle())
                .onContinuousHover { hover($0, size) }
                .gesture(SpatialTapGesture().onEnded { tap($0.location, size) })
                .modifier(TankAccess(label: label, value: spokenValue, action: action, focused: $focused))
            ForEach(Array(floats.enumerated()), id: \.element.id) { index, float in
                floatView(float, spot: spots[index], unit: TankDrawing.unit(size.height), width: size.width)
            }
        }
    }

    private var spokenValue: String {
        if !spoken.isEmpty { return spoken }
        let parts = [number.map { $0.text + " " + $0.unit }] + status.map { Optional($0.text) }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Floats

    private func value(of float: TankFloat) -> Double { pending[float.id] ?? float.value }

    private func floatSpots(_ size: CGSize) -> [(y: CGFloat, height: CGFloat)] {
        let unit = TankDrawing.unit(size.height)
        var spots: [(y: CGFloat, height: CGFloat)] = []
        for float in floats {
            let level = motion.floats[float.id]?.value ?? float.value
            var y = size.height - level * unit
            var height = float.size.height
            // Two floats close together: slimmer, and the lower one steps down a little.
            if let above = spots.last, y - above.y < 20 {
                spots[spots.count - 1].height = min(above.height, 18)
                y = max(y + 0.9 * unit, above.y + 17)
                height = min(height, 16)
            }
            spots.append((y, height))
        }
        let line = size.height - motion.level.value * unit
        let lift = motion.surface.value(at: Double((size.width - floatInset) / max(1, size.width)))
        return spots.map { abs($0.y - line) < 12 ? ($0.y + lift * 0.8, $0.height) : $0 }
    }

    private func floatView(_ float: TankFloat, spot: (y: CGFloat, height: CGFloat), unit: CGFloat, width: CGFloat) -> some View {
        FloatHandle(
            float: float, value: value(of: float), height: spot.height,
            tilt: max(-0.3, min(0.3, (motion.floats[float.id]?.velocity ?? 0) * 0.003 + motion.sway.velocity * 0.0012)),
            unit: unit,
            onMove: { new, sideways in move(float, to: new, sideways: sideways, width: width) },
            onEnd: { commit(float) })
            .position(x: width - floatInset + motion.sway.value, y: spot.y)
    }

    private func move(_ float: TankFloat, to new: Double, sideways: CGFloat, width: CGFloat) {
        let value = min(float.range.upperBound, max(float.range.lowerBound, new.rounded()))
        let old = self.value(of: float)
        motion.swing(to: max(-16, min(16, sideways * 0.35)))
        guard value != old else { return }
        pending[float.id] = value
        pushNeighbours(of: float, value: value)
        motion.splash(at: Double((width - floatInset) / width), strength: max(-6, min(6, (old - value) * 0.5)))
        sync()
    }

    /// The resume float always hangs at least two points below the limit.
    private func pushNeighbours(of float: TankFloat, value: Double) {
        guard let i = floats.firstIndex(where: { $0.id == float.id }) else { return }
        for j in floats.indices where j != i {
            let other = self.value(of: floats[j])
            if j > i, other > value - 2 { pending[floats[j].id] = value - 2 }
            if j < i, other < value + 2 { pending[floats[j].id] = min(floats[j].range.upperBound, value + 2) }
        }
    }

    private func commit(_ float: TankFloat) {
        motion.swing(to: 0)
        let changes = floats.compactMap { item in pending[item.id].map { (item, $0) } }.filter { $0.0.value != $0.1 }
        Task {
            for (item, value) in changes { await item.onCommit(value) }
            pending = [:]
            sync()
        }
    }

    // MARK: Motion

    private func sync() {
        if knownLayers.isEmpty || layers.count >= knownLayers.count { knownLayers = layers }
        motion.update(level: level, layers: layers, floats: floats.map { ($0.id, value(of: $0)) }, flows: flows)
    }

    private func hover(_ phase: HoverPhase, _ size: CGSize) {
        guard case .active(let p) = phase else { pointer = nil; return }
        defer { pointer = p }
        guard let before = pointer else { motion.stirAgain(); return }
        let line = size.height - motion.level.value * TankDrawing.unit(size.height)
        guard abs(p.y - line) < 24 else { return }
        let push = (p.y - before.y) * 0.25 + abs(p.x - before.x) * 0.06
        motion.splash(at: Double(p.x / size.width), strength: max(-2.5, min(2.5, push)))
    }

    private func tap(_ p: CGPoint, _ size: CGSize) {
        motion.splash(at: Double(p.x / size.width), strength: 7)
        action?()
    }
}

private struct TankAccess: ViewModifier {
    let label: String
    let value: String
    let action: (() -> Void)?
    let focused: FocusState<Bool>.Binding
    func body(content: Content) -> some View {
        content
            .focusable(action != nil, interactions: .activate)
            .focused(focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let action else { return .ignored }
                action()
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAddTraits(action == nil ? .isImage : .isButton)
            .accessibilityAction { action?() }
    }
}
