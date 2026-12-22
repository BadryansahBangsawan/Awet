import AwetCore
import AwetUI
import SwiftUI

/// The daily budget on its cord, over the written tank. Drag it, or focus it and use the arrow keys.
/// Its own part because a tank float shows a percent and this one shows gigabytes.
struct SSDBudgetFloat: View {
    let budget: Int64?
    /// Gigabytes the tank holds.
    let scale: Double
    let commit: (Int64?) -> Void

    /// The value under the finger; `nil` outside means not dragging, `0` means off.
    @State private var drag: (start: Int64, now: Int64)?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let unit = max(1, (size.height - 36) / 100)
            let shown: Int64 = drag?.now ?? budget ?? 0
            let percent = Double(shown) / SSDFacts.gigabyte / scale * 100
            // Off and very small budgets stay above the words at the bottom.
            let y = min(size.height - 58, max(14, size.height - percent * unit))
            let x = size.width - 36
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.float).frame(width: 1.5, height: y).offset(x: size.width - 37)
                    .allowsHitTesting(false)
                handle(shown, unit: unit).position(x: x, y: y)
            }
        }
    }

    private func handle(_ shown: Int64, unit: CGFloat) -> some View {
        let words = shown > 0 ? "\(Int((Double(shown) / SSDFacts.gigabyte).rounded()))" : t("Mati")
        let spoken = shown > 0 ? SSDFacts.text(shown) : t("Mati")
        return Text(words)
            .font(.awet(13, .bold))
            .foregroundStyle(Color.onWater)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 44, height: 24)
            .background(Color.float, in: Capsule(style: .circular))
            .overlay { FocusRing(visible: focused, radius: 12, color: .onTank) }
            .scaleEffect(drag != nil ? 1.14 : hovering ? 1.07 : 1)
            .motion(Motion.snap, value: hovering)
            .padding(8)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { move in
                        let start = drag?.start ?? budget ?? 0
                        let gigabytes = Double(start) / SSDFacts.gigabyte - Double(move.translation.height / unit) / 100 * scale
                        drag = (start, SSDFacts.budget(gigabytes: min(scale, gigabytes)) ?? 0)
                    }
                    .onEnded { _ in
                        if let drag, drag.now != drag.start { commit(drag.now > 0 ? drag.now : nil) }
                        drag = nil
                    })
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                commit(SSDFacts.stepped(budget, by: press.key == .upArrow ? 1 : -1))
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(t("Jatah tulis per hari"))
            .accessibilityValue(spoken)
            .accessibilityAdjustableAction { commit(SSDFacts.stepped(budget, by: $0 == .increment ? 1 : -1)) }
            .tip(t("Jatah tulis per hari"), t("Tarik atau pakai panah atas bawah. Paling bawah artinya mati."))
    }
}
