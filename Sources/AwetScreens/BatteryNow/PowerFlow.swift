import AwetCore
import AwetUI
import SwiftUI

/// Plug, Mac and battery joined by pipes with a valve each. The valves choose the mode; a second click goes back.
struct PowerFlow: View {
    let face: BatteryFace
    let width: CGFloat
    var compact = false
    let setMode: @MainActor (PowerMode) async -> Void
    /// The chosen watt cap, and the way to it: with `openCap` the watts into the battery become a button.
    var cap: Double? = nil
    /// What the cap is about; the watts of this moment may be higher.
    var average: Double? = nil
    var openCap: (@MainActor () -> Void)? = nil

    @State private var motion = FlowMotion()
    @State private var isBusy = false
    @Environment(\.isStill) private var isStill: Bool

    private var g: FlowGeometry { FlowGeometry(width: width, compact: compact) }
    private var canControl: Bool { face.need == .nothing }

    var body: some View {
        ZStack(alignment: .topLeading) {
            shelves
            FlowPipes(geometry: g, motion: motion)
            if !compact {
                watts(face.adapterWatts, pipe: 0, on: face.adapterOpen)
                batteryWatts
            }
            Group {
                adapter
                mac
                battery
                valveButton(0)
                valveButton(1)
                full
            }
            .disabled(!canControl)
        }
        .frame(width: width, height: g.height, alignment: .topLeading)
        .onHover { if $0 { motion.run(2) } }
        .onAppear { motion.isStill = isStill; sync() }
        .onDisappear { motion.settle() }
        .onChange(of: isStill) { motion.isStill = isStill; motion.run(0) }
        .onChange(of: face) { sync() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Aliran listrik"))
    }

    private func sync() {
        motion.update(open: [face.adapterOpen, face.batteryOpen], reversed: [false, face.isReversed])
    }

    /// Chooses a mode, or returns to normal when it is already on.
    private func toggle(_ mode: PowerMode) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await setMode(face.mode == mode ? .normal : mode)
            isBusy = false
        }
    }

    private var shelves: some View {
        ForEach([g.adapterX, g.macX, g.batteryX], id: \.self) { x in
            Shelf()
                .frame(width: g.object + g.shelfInset * 2)
                .scaleEffect(y: compact ? 2 / 3 : 1, anchor: .top)
                .offset(x: x - g.shelfInset, y: g.object)
        }
    }

    private func watts(_ text: String, pipe i: Int, on: Bool) -> some View {
        Text(text)
            .font(.value)
            .foregroundStyle(on ? Color.ink : .ink2)
            .contentTransition(.numericText())
            .motion(Motion.snap, value: text)
            .position(x: g.valveCentre(i).x, y: g.pipeY - g.valve / 2 - 18)
            .accessibilityLabel(i == 0 ? t("Dari colokan %@", text) : t("Ke baterai %@", text))
    }

    @ViewBuilder private var batteryWatts: some View {
        if let openCap {
            CapButton(text: face.batteryWatts, on: face.batteryOpen, cap: cap, average: average, action: openCap)
                .position(x: g.valveCentre(1).x, y: g.pipeY - g.valve / 2 - 18)
                .disabled(!canControl)
        } else {
            watts(face.batteryWatts, pipe: 1, on: face.batteryOpen)
        }
    }

    // MARK: Objects

    private var adapter: some View {
        object(
            x: g.adapterX, name: compact ? face.adapterWatts : t("Adaptor"), mode: .adapterOnly,
            tip: t("Pakai adaptor"), detail: t("Mac jalan dari colokan, baterai diam")
        ) { Vessel(.plug, size: g.object, level: face.adapterOpen ? 100 : 0) }
    }

    private var battery: some View {
        object(
            x: g.batteryX, name: compact ? face.batteryWatts : t("Baterai"), mode: .batteryOnly,
            tip: t("Pakai baterai"), detail: t("Colokan diistirahatkan sampai kamu matikan")
        ) { Vessel(.batteryMedium, size: g.object, level: face.level, limit: compact ? nil : Double(face.limit)) }
    }

    private var mac: some View {
        VStack(spacing: compact ? 4 : 8) {
            Vessel(solid: .laptop, size: g.object)
            FlowName(text: compact ? face.macWatts : t("Mac") + "  " + face.macWatts, on: false, compact: compact)
        }
        .frame(width: g.object)
        .offset(x: g.macX)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Mac pakai %@", face.macWatts))
        .accessibilityAddTraits(.isStaticText)
    }

    private func object<Picture: View>(
        x: CGFloat, name: String, mode: PowerMode, tip: String, detail: String, @ViewBuilder picture: () -> Picture
    ) -> some View {
        let picture = picture()
        return Button { toggle(mode) } label: {
            VStack(spacing: compact ? 4 : 8) {
                FlowLift { picture }
                FlowName(text: name, on: face.mode == mode, compact: compact)
            }
            .frame(width: g.object)
        }
        .buttonStyle(AwetPress(radius: 14, hoverScale: 1))
        .tip(tip, detail)
        .offset(x: x)
        .accessibilityAddTraits(face.mode == mode ? .isSelected : [])
    }

    /// Turning a valve is the same choice seen from the other side: closing the adapter valve means battery only.
    private func valveButton(_ i: Int) -> some View {
        let size: CGFloat = g.valve * 1.25 + 6
        let open: Bool = i == 0 ? face.adapterOpen : face.batteryOpen
        let title: String = i == 0 ? t("Keran colokan") : t("Keran baterai")
        return Button { toggle(i == 0 ? .batteryOnly : .adapterOnly) } label: {
            Color.clear.frame(width: size, height: size)
        }
        .buttonStyle(AwetPress(radius: size / 2))
        .tip(title, open ? t("Klik buat nutup") : t("Klik buat buka"))
        .accessibilityValue(open ? t("Kebuka") : t("Ketutup"))
        .position(g.valveCentre(i))
    }

    private var full: some View {
        let on: Bool = face.mode == .chargeToFull
        let box: CGRect = g.fullButton
        return Button { toggle(.chargeToFull) } label: {
            VStack(spacing: compact ? 2 : 5) {
                Icon(.arrowUpToLine, size: compact ? 14 : 20, color: on ? .primaryIcon : .ink)
                Text(verbatim: "100").font(.awet(compact ? 12 : 13, .bold)).foregroundStyle(on ? Color.onPrimary : .ink)
            }
            .frame(width: box.width, height: box.height)
            .background(on ? Color.primaryFill : .card, in: RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .circular))
        }
        .buttonStyle(AwetPress(radius: compact ? 12 : 16, hoverScale: 1.06))
        .motion(Motion.snap, value: on)
        .tip(t("Penuhi sampai 100%"), t("Sekali aja, habis itu balik ke batas"))
        .offset(x: box.minX, y: box.minY)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The watts into the battery. A gauge appears beside them while a cap is on, or under the pointer.
private struct CapButton: View {
    let text: String
    let on: Bool
    let cap: Double?
    let average: Double?
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            CapLabel(text: text, on: on, capped: cap != nil, average: cap == nil ? nil : average)
        }
        .buttonStyle(AwetPress(radius: 12, hoverScale: 1.06))
        .tip(t("Batas watt"), cap.map { t("Dibatasi %@. Klik buat ngubah", Fmt.watts($0)) } ?? t("Klik buat ngebatesin watt ke baterai"))
        .accessibilityLabel(t("Ke baterai %@, batas watt", text))
        .accessibilityValue(cap.map { Fmt.watts($0) } ?? t("Bebas"))
        .accessibilityHint(average.map { t("rata-rata %@", Fmt.watts($0)) } ?? "")
    }
}

private struct CapLabel: View {
    let text: String
    let on: Bool
    let capped: Bool
    let average: Double?
    @Environment(\.isHovered) private var isHovered: Bool

    var body: some View {
        HStack(spacing: 4) {
            if capped || isHovered { Icon(.gauge, size: 13, color: capped ? .floatText : .ink2) }
            Text(text)
                .font(.value)
                .foregroundStyle(on ? Color.ink : .ink2)
                .contentTransition(.numericText())
            if let average {
                Icon(.chartNoAxesColumn, size: 13, color: .ink2).padding(.leading, 6)
                Text(Fmt.watts(average)).font(.value).foregroundStyle(Color.ink2).contentTransition(.numericText())
            }
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 24)
        .contentShape(Rectangle())
        .motion(Motion.snap, value: text)
        .motion(Motion.snap, value: isHovered)
    }
}

private struct FlowLift<Content: View>: View {
    @Environment(\.isHovered) private var isHovered: Bool
    @ViewBuilder let content: Content
    var body: some View {
        content.offset(y: isHovered ? -4 : 0).motion(Motion.snap, value: isHovered)
    }
}

private struct FlowName: View {
    let text: String
    let on: Bool
    let compact: Bool
    var body: some View {
        Text(text)
            .font(.awet(compact ? 12 : 14))
            .foregroundStyle(on ? Color.onPrimary : .ink)
            .fixedSize()
            .padding(.horizontal, compact ? 7 : 11)
            .frame(height: compact ? 18 : 24)
            .background {
                Capsule(style: .circular).fill(Color.primaryFill).scaleEffect(on ? 1 : 0.6).opacity(on ? 1 : 0)
            }
            .motion(Motion.snap, value: on)
    }
}
