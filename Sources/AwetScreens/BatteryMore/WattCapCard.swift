import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// "Batas watt": a valve on the pipe into the battery. Turning it makes the stream thinner.
///
/// Put it in a card: `.pageCard(isPresented: $asks, width: WattCapCard.width) { WattCapCard { asks = false }.services(services) }`.
/// (`modalCard` is not drawn from inside a page until the shell's search card stops replacing the modal preference.)
public struct WattCapCard: View {
    public static let width: CGFloat = 360

    private let close: (() -> Void)?
    @Environment(\.services) private var services: AppServices
    @State private var model = WattCapModel()

    public init(close: (() -> Void)? = nil) { self.close = close }

    static var explanation: String { t("Rata-rata. Awet nyala-matiin cas gantian; pas nyala, wattnya tetap dari Mac.") }

    public var body: some View {
        let battery = services.battery
        let watts: Double? = model.watts(battery)
        VStack(spacing: 16) {
            head(watts)
            number(battery, watts)
            WattPipe(watts: watts, level: battery.status?.reading.level ?? 0) { model.turn(to: $0) } onDrop: { commit() }
            if let error = battery.lastError {
                Text(error).font(.awet(12, .medium)).foregroundStyle(Color.floatText).multilineTextAlignment(.center)
            }
            if let close { PillButton(t("Beres"), icon: .check, width: .infinity, height: 44, action: close) }
        }
        .frame(width: Self.width - 36)
    }

    private func commit() { Task { await model.commit(services.battery) } }

    private func head(_ watts: Double?) -> some View {
        HStack(spacing: 9) {
            Icon(.gauge, size: 20, color: .ink)
            Text(t("Batas watt")).font(.awet(17)).foregroundStyle(Color.ink)
            Icon(.circleHelp, size: 15, color: .ink2)
                .padding(4)
                .contentShape(Rectangle())
                .tip(t("Batas watt"), Self.explanation)
            Spacer(minLength: 0)
            TubeSwitch(isOn: watts != nil, label: t("Batasi watt")) { on in
                model.turn(to: on ? WattCapModel.start : nil)
                commit()
            }
        }
        .frame(height: 42)
    }

    private func number(_ battery: any BatteryService, _ watts: Double?) -> some View {
        let average: Double? = battery.status?.averageBatteryWatts
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(watts.map { Fmt.watts($0) } ?? t("Bebas"))
                .font(.awet(54))
                .foregroundStyle(Color.ink)
                .contentTransition(.numericText())
                .motion(Motion.snap, value: watts)
                .accessibilityLabel(t("Batas yang dipilih"))
            if watts != nil {
                Reading(
                    .chartNoAxesColumn, t("Rata-rata terukur"), average.map { t("rata-rata %@", Fmt.watts($0)) } ?? t("belum kebaca"),
                    detail: Self.explanation)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 62)
    }
}

/// Mac, pipe with its valve, battery. Drag anywhere on the pipe, or focus the valve and use the arrow keys.
private struct WattPipe: View {
    let watts: Double?
    let level: Double
    let onTurn: (Double) -> Void
    let onDrop: () -> Void

    @State private var start: Double?
    @State private var hovering = false
    @FocusState private var focused: Bool

    private static let object: CGFloat = 72
    /// Points of drag for one watt.
    private static let step: CGFloat = 4

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            standing { Vessel(solid: .laptop, size: Self.object, detail: .card) }
            pipe
            standing { Vessel(.batteryMedium, size: Self.object, level: level) }
        }
        .frame(height: Self.object + 3)
    }

    private func standing<Picture: View>(@ViewBuilder _ picture: () -> Picture) -> some View {
        VStack(spacing: 0) {
            picture()
            Shelf().frame(width: Self.object + 8)
        }
        .accessibilityHidden(true)
    }

    private var pipe: some View {
        let fraction: Double = WattCapModel.fraction(watts)
        let thickness: CGFloat = 4 + 26 * fraction
        return ZStack {
            Capsule(style: .circular).fill(Color.idle).frame(height: 30)
            RoundedRectangle(cornerRadius: thickness / 2, style: .circular).fill(Color.water).frame(height: thickness)
            HStack {
                chevrons
                Spacer(minLength: 60)
                chevrons
            }
            .padding(.horizontal, 10)
            .opacity(thickness > 14 ? 1 : 0)
            valve(fraction)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.object)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .gesture(drag)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            nudge(press.key == .upArrow || press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .motion(Motion.water, value: fraction)
        .motion(Motion.snap, value: hovering || start != nil)
        .tip(t("Keran watt"), t("Geser buat ngecilin atau gedein. ") + WattCapCard.explanation)
        .accessibilityElement()
        .accessibilityLabel(t("Keran watt"))
        .accessibilityValue(watts.map { Fmt.watts($0) } ?? t("Bebas"))
        .accessibilityAdjustableAction { nudge($0 == .increment ? 1 : -1) }
    }

    private var chevrons: some View {
        HStack(spacing: 6) {
            Icon(.chevronRight, size: 13, color: .onWater)
            Icon(.chevronRight, size: 13, color: .onWater)
        }
    }

    private func valve(_ fraction: Double) -> some View {
        ZStack {
            Circle().fill(Color.float)
            // Level when wide open, nearly upright at the smallest cap.
            Capsule(style: .circular).fill(Color.ink).frame(width: 58, height: 11)
                .rotationEffect(.degrees(-74 * (1 - fraction)))
            Circle().fill(Color.ink).frame(width: 19, height: 19)
        }
        .frame(width: 46, height: 46)
        .overlay { FocusRing(visible: focused, radius: 23) }
        .scaleEffect(start != nil ? 1.14 : hovering ? 1.07 : 1)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { move in
                let from = start ?? watts ?? ChargeSettings.wattsRange.upperBound
                start = from
                let next = WattCapModel.clamp(from + Double((move.translation.width - move.translation.height) / Self.step))
                if next != watts {
                    if Int(next) % 5 == 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                    onTurn(next)
                }
            }
            .onEnded { _ in
                start = nil
                onDrop()
            }
    }

    private func nudge(_ by: Double) {
        onTurn((watts ?? ChargeSettings.wattsRange.upperBound) + by)
        onDrop()
    }
}
