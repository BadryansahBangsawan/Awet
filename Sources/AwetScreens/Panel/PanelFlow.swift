import AwetCore
import AwetUI
import SwiftUI

/// Plug, Mac and battery with a valve on each pipe, at menu bar size. A second click goes back to normal.
struct PanelFlow: View {
    let face: PanelFace
    let setMode: @MainActor (PowerMode) async -> Void

    @State private var isBusy = false

    private static let object: CGFloat = 50
    private static let adapterX: CGFloat = 6
    private static let macX: CGFloat = 96
    private static let batteryX: CGFloat = 186
    private static let pipeY: CGFloat = 30

    var body: some View {
        ZStack(alignment: .topLeading) {
            shelves
            pipe(from: Self.adapterX, to: Self.macX, open: face.adapterOpen, title: t("Keran colokan"), closes: .batteryOnly)
            pipe(from: Self.macX, to: Self.batteryX, open: face.batteryOpen, title: t("Keran baterai"), closes: .adapterOnly)
            object(x: Self.adapterX, name: face.adapterWatts, mode: .adapterOnly, tip: t("Pakai adaptor"), detail: t("Mac jalan dari colokan, baterai diam")) {
                Vessel(.plug, size: Self.object, level: face.adapterOpen ? 100 : 0)
            }
            mac
            object(x: Self.batteryX, name: face.batteryWatts, mode: .batteryOnly, tip: t("Pakai baterai"), detail: t("Colokan diistirahatkan sampai kamu matikan")) {
                Vessel(.batteryMedium, size: Self.object, level: face.level)
            }
            full
        }
        .frame(width: 280, height: 72, alignment: .topLeading)
        .disabled(!face.canControl)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Aliran listrik"))
    }

    private func toggle(_ mode: PowerMode) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await setMode(face.mode == mode ? .normal : mode)
            isBusy = false
        }
    }

    private var shelves: some View {
        ForEach([Self.adapterX, Self.macX, Self.batteryX], id: \.self) { x in
            RoundedRectangle(cornerRadius: 1, style: .circular)
                .fill(Color.idle)
                .frame(width: Self.object + 8, height: 2)
                .offset(x: x - 4, y: Self.object)
        }
    }

    /// Turning a valve is the same choice seen from the other side: closing the adapter valve means battery only.
    private func pipe(from: CGFloat, to: CGFloat, open: Bool, title: String, closes: PowerMode) -> some View {
        let start: CGFloat = from + Self.object + 5
        let length: CGFloat = to - 5 - start
        return ZStack {
            Capsule(style: .circular).fill(Color.idle).frame(width: length, height: 8)
            Capsule(style: .circular).fill(Color.water)
                .frame(width: open ? length : 0, height: 8)
                .frame(width: length, alignment: .leading)
            Button { toggle(closes) } label: {
                ZStack {
                    Circle().fill(open ? Color.float : .idle).frame(width: 16, height: 16)
                    Capsule(style: .circular).fill(Color.ink).frame(width: 20, height: 4)
                        .rotationEffect(.degrees(open ? 0 : 90))
                    Circle().fill(Color.ink).frame(width: 6.4, height: 6.4)
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(AwetPress(radius: 12, hoverScale: 1.15))
            .tip(title, open ? t("Klik buat nutup") : t("Klik buat buka"))
            .accessibilityValue(open ? t("Kebuka") : t("Ketutup"))
        }
        .frame(width: length, height: 24)
        .offset(x: start, y: Self.pipeY - 12)
        .motion(Motion.slide, value: open)
    }

    private var mac: some View {
        VStack(spacing: 4) {
            Vessel(solid: .laptop, size: Self.object)
            PanelName(text: face.macWatts, on: false)
        }
        .frame(width: Self.object)
        .offset(x: Self.macX)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Mac pakai %@", face.macWatts))
    }

    private func object<Picture: View>(
        x: CGFloat, name: String, mode: PowerMode, tip: String, detail: String, @ViewBuilder picture: () -> Picture
    ) -> some View {
        let picture = picture()
        return Button { toggle(mode) } label: {
            VStack(spacing: 4) {
                picture
                PanelName(text: name, on: face.mode == mode)
            }
            .frame(width: Self.object)
        }
        .buttonStyle(AwetPress(radius: 14, hoverScale: 1.04))
        .tip(tip, "\(name). \(detail)")
        .offset(x: x)
        .accessibilityAddTraits(face.mode == mode ? .isSelected : [])
    }

    private var full: some View {
        let on: Bool = face.mode == .chargeToFull
        return Button { toggle(.chargeToFull) } label: {
            VStack(spacing: 2) {
                Icon(.arrowUpToLine, size: 14, color: on ? .primaryIcon : .ink)
                Text(verbatim: "100").font(.awet(12, .bold)).foregroundStyle(on ? Color.onPrimary : .ink)
            }
            .frame(width: 32, height: 44)
            .background(on ? Color.primaryFill : .card, in: RoundedRectangle(cornerRadius: 12, style: .circular))
        }
        .buttonStyle(AwetPress(radius: 12, hoverScale: 1.06))
        .motion(Motion.snap, value: on)
        .tip(t("Penuhi sampai 100%"), t("Sekali aja, habis itu balik ke batas"))
        .offset(x: Self.batteryX + Self.object + 6, y: 2)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct PanelName: View {
    let text: String
    let on: Bool
    var body: some View {
        Text(text)
            .font(.awet(12))
            .foregroundStyle(on ? Color.onPrimary : .ink)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background {
                Capsule(style: .circular).fill(Color.primaryFill).scaleEffect(on ? 1 : 0.6).opacity(on ? 1 : 0)
            }
            .motion(Motion.snap, value: on)
    }
}
