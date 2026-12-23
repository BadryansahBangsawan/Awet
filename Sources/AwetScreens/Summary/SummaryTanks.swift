import AwetCore
import AwetUI
import SwiftUI

/// 0 for the small tank, 1 for the big one. The number grows with its tank.
private struct GrowingSize: ViewModifier, Animatable {
    var big: Double
    let narrow: CGFloat
    let wide: CGFloat
    let make: (Double) -> AnyView
    var animatableData: Double {
        get { big }
        set { big = newValue }
    }
    func body(content: Content) -> some View {
        make(big).frame(width: narrow + (wide - narrow) * big)
    }
}

extension View {
    fileprivate func growing(big: Bool, narrow: CGFloat, wide: CGFloat, make: @escaping (Double) -> AnyView) -> some View {
        modifier(GrowingSize(big: big ? 1 : 0, narrow: narrow, wide: wide, make: make))
    }
}

/// Battery and disk side by side. A click on the small one makes it the big one; the big one opens its room.
struct SummaryTanks: View {
    @Binding var diskFirst: Bool
    let size: CGSize
    @Environment(\.services) private var services: AppServices
    @Environment(\.isStill) private var isStill: Bool
    @Environment(Navigator.self) private var navigator: Navigator

    var body: some View {
        let wide: CGFloat = ((size.width - 12) * 424 / 672).rounded()
        let narrow: CGFloat = size.width - 12 - wide
        HStack(spacing: Metrics.gap) {
            if let status = services.battery.status {
                let face = BatteryFace(status)
                EmptyView().growing(big: !diskFirst, narrow: narrow, wide: wide) { AnyView(battery(face, big: $0)) }
                EmptyView().growing(big: diskFirst, narrow: narrow, wide: wide) { AnyView(disk(big: $0)) }
            } else {
                disk(big: 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(isStill ? nil : Motion.slide, value: diskFirst)
    }

    private func battery(_ face: BatteryFace, big: Double) -> some View {
        let isFull: Bool = face.mode == .chargeToFull
        return Tank(
            level: face.level, label: t("Baterai"), spoken: face.spoken, number: TankNumber(face.percent, size: 64 + 48 * big),
            status: face.status, flows: face.isCharging, showsScale: big > 0.5,
            floats: face.need == .nothing || face.need == .cutoffFailed ? LimitEditor(battery: services.battery).floats(face) : [],
            action: { diskFirst ? diskFirst = false : navigator.open(.battery, page: "now") })
            .overlay(alignment: .bottomTrailing) {
                if big > 0.6, face.need == .nothing {
                    RoundButton(
                        isFull ? .check : .arrowUpToLine, label: isFull ? t("Balik ke batas biasa") : t("Penuhi sampai 100%"),
                        detail: isFull ? "" : t("Sekali aja, habis itu balik ke batas"), size: 42, look: .onWater
                    ) { Task { await services.battery.setMode(isFull ? .normal : .chargeToFull) } }
                    .padding(14)
                    .transition(.scale.combined(with: .opacity))
                }
            }
    }

    private func disk(big: Double) -> some View {
        let space = services.cleanup.disk
        let total: Double = Double(max(1, space.totalBytes))
        let free = Fmt.size(space.freeBytes)
        // What is ticked, as in the panel and the rail.
        let junk: [(kind: JunkKind, bytes: Int64)] = services.cleanup.groups.filter { !$0.kind.isPersonal }
            .map { group in (group.kind, group.items.filter(\.suggested).reduce(0) { $0 + $1.bytes }) }
            .filter { $0.bytes > 0 }
        let bytes: Int64 = junk.reduce(0) { $0 + $1.bytes }
        let layers: [TankLayer] = junk.enumerated().map { i, group in
            TankLayer(id: group.kind.rawValue, percent: Double(group.bytes) / total * 100, color: Color.sands[i % Color.sands.count])
        }
        let state = JunkState(services.cleanup)
        let spoken: String = bytes > 0 || state == .clean
            ? t("%@ kosong, %@ bisa dikuras", Fmt.bytes(space.freeBytes), Fmt.bytes(bytes))
            : t("%@ kosong", Fmt.bytes(space.freeBytes)) + ", " + state.words
        return Tank(
            level: (total - Double(space.freeBytes)) / total * 100, label: t("Disk"),
            spoken: spoken, number: TankNumber(free.value, unit: free.unit + " " + t("kosong"), size: 46 + 18 * big),
            status: [TankStatus(state.icon, state.words)], layers: layers,
            action: { big < 0.5 ? diskFirst = true : navigator.open(.cleanup, page: "clean") })
            .overlay(alignment: .bottomTrailing) {
                if big > 0.6 {
                    RoundButton(.arrowRight, label: t("Buka Bersihkan"), size: 42, look: .onWater) { navigator.open(.cleanup, page: "clean") }
                        .padding(14)
                        .transition(.scale.combined(with: .opacity))
                }
            }
    }
}
