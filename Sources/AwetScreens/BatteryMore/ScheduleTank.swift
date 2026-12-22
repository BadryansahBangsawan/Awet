import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// One day as water: its height is the limit in force. Floats set the limit, edges set the hours.
struct ScheduleTank: View {
    let segments: [ScheduleMath.Segment]
    let rules: [ChargeRule]
    /// Minutes after midnight, only on today.
    let now: Int?
    let onLimit: (ScheduleMath.Segment, Int) -> Void
    let onEdge: (Int, Int) -> Void
    let onDrop: () -> Void
    let onOpen: (ScheduleMath.Segment) -> Void

    static let samples = 343
    static let radius: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let size: CGSize = proxy.size
            let levels = Levels(values: Self.levels(segments, width: size.width))
            ZStack(alignment: .topLeading) {
                ScheduleWater(levels: levels)
                    .motion(Motion.water, value: levels)
                    .accessibilityHidden(true)
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    ScheduleSegment(segment: segment, rule: rules.first { $0.id == segment.ruleID }, size: size, index: index) {
                        onLimit(segment, $0)
                    } onDrop: {
                        onDrop()
                    } onOpen: {
                        onOpen(segment)
                    }
                }
                ForEach(Array(segments.enumerated().dropFirst()), id: \.offset) { index, segment in
                    ScheduleEdge(minute: segment.start, size: size) { onEdge(index, $0) } onDrop: { onDrop() }
                }
                if let now { clock(now, size) }
            }
        }
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
    }

    static func unit(_ height: CGFloat) -> CGFloat { (height - 58) / 100 }

    private func clock(_ minute: Int, _ size: CGSize) -> some View {
        let x: CGFloat = size.width * CGFloat(minute) / CGFloat(ScheduleMath.day)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.onTank).frame(width: 1.5, height: size.height).offset(x: x)
            Text(Fmt.clock(minute: minute))
                .font(.awet(12, .bold))
                .foregroundStyle(Color.onWater)
                .frame(width: 44, height: 20)
                .background(Color.onTank, in: Capsule(style: .circular))
                .offset(x: min(size.width - 46, max(2, x - 22)), y: 9)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Sekarang jam %@", Fmt.clock(minute: minute)))
    }

    /// The design's curve: flat stretches joined by an S, 14 points to each side of a change.
    static func levels(_ segments: [ScheduleMath.Segment], width: CGFloat) -> [Double] {
        guard width > 0, !segments.isEmpty else { return [] }
        func x(_ minute: Int) -> CGFloat { width * CGFloat(minute) / CGFloat(ScheduleMath.day) }
        return (0..<samples).map { i -> Double in
            let at = width * CGFloat(i) / CGFloat(samples - 1)
            for (left, right) in zip(segments, segments.dropFirst()) {
                let edge = x(right.start)
                let r = min(radius, (x(left.end) - x(left.start)) / 2, (x(right.end) - x(right.start)) / 2)
                guard r > 0, abs(at - edge) < r else { continue }
                // x(t) of a cubic with both controls on the edge rises with t, so bisection finds t.
                var low = 0.0, high = 1.0
                for _ in 0..<24 {
                    let mid = (low + high) / 2
                    let u = 1 - mid
                    if edge - r * CGFloat(u * u * u) + r * CGFloat(mid * mid * mid) < at { low = mid } else { high = mid }
                }
                return Double(left.limit) + Double(right.limit - left.limit) * low * low * (3 - 2 * low)
            }
            let segment = segments.last { x($0.start) <= at } ?? segments[0]
            return Double(segment.limit)
        }
    }
}

private struct ScheduleWater: View, Animatable {
    var levels: Levels
    var animatableData: Levels {
        get { levels }
        set { levels = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let unit = ScheduleTank.unit(size.height)
            hours(in: context, size: size, .onTank2)
            let water = levels.area(width: size.width, height: size.height) { size.height - CGFloat($0) * unit }
            context.fill(water, with: .color(.water))
            var wet = context
            wet.clip(to: water)
            hours(in: wet, size: size, .onWater)
        }
    }

    private func hours(in context: GraphicsContext, size: CGSize, _ color: Color) {
        for hour in [0, 6, 12, 18] {
            let text = Text(String(format: "%02d", hour)).font(.tab).foregroundStyle(color)
            context.draw(text, at: CGPoint(x: CGFloat(hour) / 24 * size.width + 12, y: size.height - 15), anchor: .leading)
        }
    }
}

/// Cord, float and place of one stretch of the day.
private struct ScheduleSegment: View {
    let segment: ScheduleMath.Segment
    let rule: ChargeRule?
    let size: CGSize
    let index: Int
    let onLimit: (Int) -> Void
    let onDrop: () -> Void
    let onOpen: () -> Void

    @State private var start: Int?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let unit: CGFloat = ScheduleTank.unit(size.height)
        let minutes: Int = segment.end - segment.start
        let width: CGFloat = size.width * CGFloat(minutes) / CGFloat(ScheduleMath.day)
        let x: CGFloat = size.width * CGFloat(segment.start + segment.end) / CGFloat(2 * ScheduleMath.day)
        let y: CGFloat = size.height - CGFloat(segment.limit) * unit
        let narrow: Bool = width < 50
        // Never wider than its own stretch, so the floats of short neighbours stay apart.
        let pill: CGFloat = narrow ? max(10, min(26, width - 2)) : 44
        let name: String = segment.place?.title ?? t("Di luar aturan")
        let hours: String = "\(Fmt.clock(minute: segment.start))–\(Fmt.clock(minute: segment.end % ScheduleMath.day))"
        let days: String = rule.map { t("Berlaku %@", Weekdays.summary($0.days)) } ?? t("Batas biasa, dipakai kalau nggak ada aturan")
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.float).frame(width: 1.5, height: max(0, y)).position(x: x, y: y / 2)
                .allowsHitTesting(false)
            if let place = segment.place, !narrow {
                Button(action: onOpen) {
                    Icon(place.icon, size: 26, color: .onWater).frame(width: 34, height: 34)
                }
                .buttonStyle(AwetPress(radius: 10, hoverScale: 1.12))
                .tip(t("Ubah aturan %@", place.title), "\(hours), \(days)")
                .position(x: x, y: size.height - CGFloat(segment.limit > 80 ? 60 : segment.limit) * unit + 35)
            }
            Text(pill < 22 ? "" : narrow ? "\(segment.limit)" : "\(segment.limit)%")
                .font(.awet(12, .bold))
                .foregroundStyle(Color.onWater)
                .frame(width: pill, height: 20)
                .background(Color.float, in: Capsule(style: .circular))
                .overlay { FocusRing(visible: focused, radius: 10, color: .onTank) }
                .scaleEffect(start != nil ? 1.14 : hovering ? 1.07 : 1)
                .padding(5)
                .contentShape(Rectangle())
                .onHover { inside in
                    hovering = inside
                    if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
                .gesture(drag(unit))
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    nudge(press.key == .upArrow ? ScheduleMath.limitStep : -ScheduleMath.limitStep)
                    return .handled
                }
                .onKeyPress(.return) {
                    onOpen()
                    return .handled
                }
                .tip("\(name) \(segment.limit)%", "\(hours). \(days)")
                .accessibilityElement()
                .accessibilityLabel(t("Batas %@, %@", name, hours))
                .accessibilityValue("\(segment.limit)%")
                .accessibilityAdjustableAction { nudge($0 == .increment ? ScheduleMath.limitStep : -ScheduleMath.limitStep) }
                .position(x: x, y: y)
        }
        .motion(Motion.water, value: [Double(x), Double(y)])
        .motion(Motion.snap, value: hovering)
        .motion(Motion.snap, value: start != nil)
    }

    private func drag(_ unit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { move in
                let from = start ?? segment.limit
                start = from
                let next = ScheduleMath.snapLimit(Double(from) - Double(move.translation.height / unit))
                if next != segment.limit {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    onLimit(next)
                }
            }
            .onEnded { _ in
                start = nil
                onDrop()
            }
    }

    private func nudge(_ by: Int) {
        onLimit(ScheduleMath.snapLimit(Double(segment.limit + by)))
        onDrop()
    }
}

/// The line between two stretches. It shows itself under the pointer and moves the hour.
private struct ScheduleEdge: View {
    let minute: Int
    let size: CGSize
    let onMove: (Int) -> Void
    let onDrop: () -> Void

    @State private var start: Int?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let x: CGFloat = size.width * CGFloat(minute) / CGFloat(ScheduleMath.day)
        let shown: Bool = hovering || focused || start != nil
        ZStack {
            Capsule(style: .circular).fill(Color.float).frame(width: 4, height: 44).opacity(shown ? 1 : 0)
            if start != nil {
                Text(Fmt.clock(minute: minute))
                    .font(.awet(12, .bold))
                    .foregroundStyle(Color.onWater)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Color.float, in: Capsule(style: .circular))
                    .offset(y: -36)
            }
        }
        .frame(width: 14, height: 120)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(drag)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            nudge(press.key == .rightArrow ? ScheduleMath.timeStep : -ScheduleMath.timeStep)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(t("Pergantian jam"))
        .accessibilityValue(Fmt.clock(minute: minute))
        .accessibilityAdjustableAction { nudge($0 == .increment ? ScheduleMath.timeStep : -ScheduleMath.timeStep) }
        // Low in the water, clear of the floats.
        .position(x: x, y: size.height - 90)
        .motion(Motion.water, value: Double(x))
        .motion(Motion.snap, value: shown)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { move in
                let from = start ?? minute
                start = from
                let next = ScheduleMath.snapTime(from + Int(move.translation.width / size.width * CGFloat(ScheduleMath.day)))
                if next != minute {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    onMove(next)
                }
            }
            .onEnded { _ in
                start = nil
                onDrop()
            }
    }

    private func nudge(_ by: Int) {
        onMove(minute + by)
        onDrop()
    }
}
