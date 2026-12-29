import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// 40 to 100 degrees as a staircase of water: each step is a level of the cooler, its handle where it starts,
/// and the chip's temperature as a line.
struct CoolerStairs: View {
    let size: CGSize
    let steps: [Double]
    /// nil when the chip cannot be read; no line then.
    let chip: Double?
    let onMove: ([Double]) -> Void

    private var perDegree: CGFloat { size.width / 60 }
    private func x(_ degrees: Double) -> CGFloat { CGFloat(degrees - 40) * perDegree }
    /// Height of a step by the watts it takes, as drawn on a card 300 high.
    private func y(_ watts: Int) -> CGFloat { (254 - CGFloat(watts - 2) * 214 / 38) * size.height / 300 }

    /// Fan only, then the five levels.
    private static let watts = [CoolerOutput.fanOnly.expectedWatts] + CoolerOutput.watts

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.tank
            stairs(closed: true).fill(Color.water)
            stairs(closed: false).stroke(Color.float, lineWidth: 3)
            labels
            temperature
            ForEach(steps.indices, id: \.self) { index in
                StepHandle(
                    index: index, steps: steps, perDegree: perDegree,
                    center: CGPoint(x: x(steps[index]), y: (y(Self.watts[index]) + y(Self.watts[index + 1])) / 2), onMove: onMove)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Tangga tenaga pendingin"))
    }

    private func stairs(closed: Bool) -> Path {
        var p = Path()
        var at = y(Self.watts[0])
        p.move(to: CGPoint(x: 0, y: at))
        for (index, step) in steps.enumerated() {
            p.addLine(to: CGPoint(x: x(step), y: at))
            at = y(Self.watts[index + 1])
            p.addLine(to: CGPoint(x: x(step), y: at))
        }
        p.addLine(to: CGPoint(x: size.width, y: at))
        if closed {
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            p.addLine(to: CGPoint(x: 0, y: size.height))
            p.closeSubpath()
        }
        return p
    }

    private var labels: some View {
        let bounds = [40.0] + steps + [100]
        return ZStack(alignment: .topLeading) {
            // A fan-only stretch too short for its words stays empty.
            if let first = steps.first, x(first) >= 90 {
                Text(t("Kipas aja")).font(.awet(13)).foregroundStyle(Color.onTank).fixedSize()
                    .position(x: 51, y: y(Self.watts[0]) - 14)
            }
            ForEach(1..<steps.count, id: \.self) { level in
                Text("\(Self.watts[level])").font(.awet(13, .bold)).foregroundStyle(Color.onTank).fixedSize()
                    .position(x: (x(bounds[level]) + x(bounds[level + 1])) / 2, y: y(Self.watts[level]) - 14)
            }
            HStack(spacing: 6) {
                Icon(.snowflake, size: 15, color: .onTank2)
                Text(CoolerFacts.watts(Double(Self.watts[5]))).font(.awet(14, .bold)).foregroundStyle(Color.onTank).fixedSize()
            }
            // Out of the way of the temperature when that stands at the right.
            .position(x: chip.map { x($0) > size.width - 160 } == true ? x(min(100, chip ?? 40)) - 70 : size.width - 78, y: y(Self.watts[5]) - 18)
            ForEach(Array(stride(from: 45.0, through: 95, by: 10)), id: \.self) { degrees in
                Text(CoolerFacts.degrees(degrees)).font(.awet(12, .bold)).foregroundStyle(Color.onWater).fixedSize()
                    .position(x: x(degrees), y: size.height - 17)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var temperature: some View {
        if let chip {
            let at = x(min(100, max(40, chip)))
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.onTank.opacity(0.55)).frame(width: 2, height: size.height - 38).offset(x: at - 1, y: 38)
                Text(CoolerFacts.degrees(chip)).font(.awet(13, .bold)).foregroundStyle(Color.onWater)
                    .frame(width: 52, height: 24)
                    .background(Color.onTank, in: Capsule(style: .circular))
                    .offset(x: min(size.width - 56, max(4, at - 26)), y: 14)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t("Suhu chip sekarang %@", CoolerFacts.degrees(chip)))
        }
    }
}

/// One orange handle: drag, arrow keys or VoiceOver adjust.
private struct StepHandle: View {
    let index: Int
    let steps: [Double]
    let perDegree: CGFloat
    let center: CGPoint
    let onMove: ([Double]) -> Void

    @State private var start: Double?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let value = steps[index]
        let name = t("Tingkat %@ mulai", "\(index + 1)")
        Circle()
            .fill(Color.float)
            .frame(width: 16, height: 16)
            .overlay { FocusRing(visible: focused, radius: 8, color: .onTank) }
            .scaleEffect(start != nil ? 1.3 : hovering ? 1.15 : 1)
            // Two steps 2 degrees apart are about 23 points apart.
            .frame(width: 22, height: 34)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .gesture(drag)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) { press in
                nudge(press.key == .rightArrow || press.key == .upArrow ? 1 : -1)
                return .handled
            }
            .tip("\(name) \(CoolerFacts.degrees(value))")
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(CoolerFacts.degrees(value))
            .accessibilityAdjustableAction { nudge($0 == .increment ? 1 : -1) }
            .motion(Motion.snap, value: hovering)
            .motion(Motion.snap, value: start != nil)
            .position(center)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { move in
                let from = start ?? steps[index]
                start = from
                let next = CoolerFacts.dragStep(steps, index, from: from, translation: move.translation.width, perDegree: perDegree)
                guard next != steps else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                onMove(next)
            }
            .onEnded { _ in start = nil }
    }

    private func nudge(_ by: Double) { onMove(CoolerFacts.moveStep(steps, index, to: steps[index] + by)) }
}
