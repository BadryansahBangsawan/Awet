import AwetCore
import AwetUI
import SwiftUI

/// Pilih maskot: fourteen mascots, a size slider and where they show up.
struct MascotPage: View {
    /// Snapshots open with the real size already shown.
    var showsRealSize = false
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @Environment(\.displayScale) private var displayScale: CGFloat
    @State private var jumped: String?
    /// True while the size is being changed, by hand or by key.
    @State private var isSizing = false
    @FocusState private var focus: String?

    private var preferences: Preferences { services.preferences }

    var body: some View {
        let stage: CGFloat = roomSize.height - 224
        VStack(spacing: 12) {
            grid(height: stage)
                .overlay(alignment: .bottom) { realSize(height: stage) }
                .zIndex(1)
            sizeRow.frame(width: roomSize.width, height: 56)
            placements.frame(width: roomSize.width, height: 132)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
        .roomHeader { BackHeader(title: t("Maskot")) }
    }

    private func grid(height: CGFloat) -> some View {
        let column: CGFloat = (roomSize.width / 7).rounded(.down)
        let top: CGFloat = 8 + max(0, (height - 300) / 2).rounded()
        return ZStack(alignment: .topLeading) {
            ForEach(Array(MascotSheet.ids.enumerated()), id: \.element) { i, id in
                mascot(id, index: i)
                    .frame(width: column, height: 140)
                    .offset(x: (roomSize.width * CGFloat(i % 7) / 7).rounded(), y: top + CGFloat(i / 7) * 144)
            }
        }
        .frame(width: roomSize.width, height: height, alignment: .topLeading)
        .background(Color.sand1, in: RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Maskot"))
    }

    private func mascot(_ id: String, index: Int) -> some View {
        let chosen = preferences.mascotID == id
        let sheet = MascotSheet.cached(id)
        let name: String = sheet?.info.name ?? id
        return Button { choose(id) } label: {
            MascotCell(sheet: sheet, name: name, chosen: chosen, justChosen: jumped == id, index: index)
        }
        .buttonStyle(AwetPress(radius: 14, hoverScale: 1))
        .focused($focus, equals: id)
        .onKeyPress(.return) { choose(id); return .handled }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { move(from: index, $0.key) }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=-")) { press in
            resize(by: press.characters == "-" ? -1 : 1)
            return .handled
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func choose(_ id: String) {
        isSizing = false
        guard preferences.mascotID != id else { return }
        jumped = id
        preferences.mascotID = id
    }

    private func move(from index: Int, _ key: KeyEquivalent) -> KeyPress.Result {
        let step = key == .leftArrow ? -1 : key == .rightArrow ? 1 : key == .upArrow ? -7 : 7
        let next = index + step
        guard MascotSheet.ids.indices.contains(next) else { return .handled }
        isSizing = false
        focus = MascotSheet.ids[next]
        return .handled
    }

    private func resize(by steps: Int) {
        isSizing = true
        preferences.mascotSize = MascotSize.clamp(preferences.mascotSize + steps)
    }

    /// While the slider is in use: the chosen mascot at the size it will have on the desktop.
    private func realSize(height: CGFloat) -> some View {
        let shown = showsRealSize || isSizing
        return ZStack(alignment: .bottom) {
            if shown, let sheet = MascotSheet.cached(preferences.mascotID) {
                RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular).fill(Color.sand1)
                Color.sand2.frame(height: 14)
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Metrics.tankRadius, bottomTrailingRadius: Metrics.tankRadius))
                MascotSprite(sheet: sheet, pixel: MascotSize.points(step: preferences.mascotSize, scale: displayScale))
                    .padding(.bottom, 10)
            }
        }
        .frame(width: roomSize.width, height: height, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(isStill ? nil : Motion.card, value: shown)
    }

    private var sizeRow: some View {
        let sheet = MascotSheet.cached(preferences.mascotID)
        return HStack(spacing: 16) {
            if let sheet { MascotSprite(sheet: sheet, pixel: 0.45, moves: false).frame(width: 24, height: 34).offset(y: -3) }
            SizeSlider(step: preferences.mascotSize, isSizing: $isSizing) { preferences.mascotSize = MascotSize.clamp($0) }
            if let sheet { MascotSprite(sheet: sheet, pixel: 0.85, moves: false).frame(width: 48, height: 64).offset(y: -7) }
        }
    }

    private var placements: some View {
        HStack(spacing: 12) {
            place(.both, t("Dobel"), island: true, desktop: true)
            place(.island, t("Island saja"), island: true, desktop: false)
            place(.desktop, t("Desktop saja"), island: false, desktop: true)
        }
    }

    private func place(_ placement: CompanionPlacement, _ name: String, island: Bool, desktop: Bool) -> some View {
        let on = preferences.placement == placement
        let width: CGFloat = ((roomSize.width - 24) / 3).rounded(.down)
        return Button {
            isSizing = false
            preferences.placement = placement
        } label: {
            PlacementPicture(
                name: name, on: on, island: island, sheet: desktop ? MascotSheet.cached(preferences.mascotID) : nil, width: width)
        }
        .buttonStyle(AwetPress(radius: 12, hoverScale: 1.03))
        .accessibilityLabel(t("Muncul di: %@", name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Breathes, waves under the pointer, jumps when picked.
private struct MascotCell: View {
    let sheet: MascotSheet?
    let name: String
    let chosen: Bool
    let justChosen: Bool
    let index: Int
    @Environment(\.isHovered) private var isHovered: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color.clear
                if let sheet {
                    MascotSprite(
                        sheet: sheet, play: play, pixel: 1.5, stillState: chosen ? "selesai" : "santai",
                        stillFrame: chosen ? 8 : 0, shift: chosen || isHovered ? 0 : index * 3)
                } else {
                    Vessel(.circleHelp, size: 72, level: 0)
                }
            }
            .frame(height: 108, alignment: .bottom)
            Text(name)
                .font(.awet(14))
                .foregroundStyle(Color.onWater)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, chosen ? 13 : 0)
                .frame(height: 26)
                .background { if chosen { Capsule(style: .circular).fill(Color.float) } }
                .padding(.top, 4)
        }
        .contentShape(Rectangle())
    }

    private var play: MascotPlay {
        if justChosen && chosen { return MascotPlay(once: "lompat", loop: "selesai", pause: 3) }
        if isHovered { return MascotPlay(loop: "butuh") }
        return chosen ? MascotPlay(loop: "selesai", pause: 3) : MascotPlay(loop: "santai")
    }
}

/// Seven stops. Drag, click, arrow keys or VoiceOver.
private struct SizeSlider: View {
    let step: Int
    @Binding var isSizing: Bool
    let onChange: (Int) -> Void
    @State private var isDragging = false
    @FocusState private var focused: Bool
    private let width: CGFloat = 440
    private var gap: CGFloat { (width - 8) / 6 }

    var body: some View {
        let x: CGFloat = 4 + gap * CGFloat(step)
        ZStack(alignment: .leading) {
            Capsule().fill(Color.idle).frame(height: 4)
            Capsule().fill(Color.float).frame(width: x, height: 4)
            ForEach(0..<7, id: \.self) { i in
                Circle().fill(i <= step ? Color.float : Color.idle).frame(width: 8, height: 8).offset(x: gap * CGFloat(i))
            }
            Circle().fill(Color.float).frame(width: 24, height: 24)
                .scaleEffect(isDragging ? 1.18 : 1)
                .overlay { FocusRing(visible: focused, radius: 12) }
                .offset(x: x - 12)
        }
        .frame(width: width, height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    isDragging = true
                    isSizing = true
                    let next = MascotSize.clamp(Int(((drag.location.x - 4) / gap).rounded()))
                    if next != step { onChange(next) }
                }
                .onEnded { _ in
                    isDragging = false
                    isSizing = false
                })
        .motion(Motion.snap, value: step)
        .motion(Motion.snap, value: isDragging)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { if !focused { isSizing = false } }
        .onDisappear { isSizing = false }
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow]) { press in
            change(to: step + (press.key == .leftArrow || press.key == .downArrow ? -1 : 1))
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=-")) { press in
            change(to: step + (press.characters == "-" ? -1 : 1))
            return .handled
        }
        .tip(t("Ukuran maskot"))
        .accessibilityElement()
        .accessibilityLabel(t("Ukuran maskot"))
        .accessibilityValue(t("%@ dari 7", Fmt.number(Double(step + 1))))
        .accessibilityAdjustableAction { onChange(step + ($0 == .increment ? 1 : -1)) }
    }

    private func change(to next: Int) {
        isSizing = true
        onChange(next)
    }
}

/// A tiny screen: island at the top, mascot on the desktop, or both.
private struct PlacementPicture: View {
    let name: String
    let on: Bool
    let island: Bool
    let sheet: MascotSheet?
    let width: CGFloat
    @Environment(\.isHovered) private var isHovered: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            screen.offset(x: ((width - 116) / 2).rounded(), y: isHovered ? 1 : 4)
            Shelf(color: on ? .ink : isHovered ? .ink2 : .idle).frame(width: width).offset(y: 84)
            HStack(spacing: 7) {
                if on { Icon(.check, size: 16, color: .floatText) }
                Text(name).font(.awet(15)).foregroundStyle(on ? Color.ink : .ink2)
            }
            .frame(width: width, height: 26)
            .offset(y: 95)
        }
        .frame(width: width, height: 132, alignment: .topLeading)
        .motion(Motion.snap, value: isHovered)
        .motion(Motion.slide, value: on)
    }

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            Color.sand1
            Hill().fill(Color.sand2).frame(width: 116, height: 32).offset(y: 44)
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                .fill(Color.onWater)
                .frame(width: island ? 52 : 32, height: island ? 16 : 6)
                .offset(x: island ? 32 : 42)
            if island { Circle().fill(Color.float).frame(width: 6, height: 6).offset(x: 38, y: 5) }
            if let sheet { MascotSprite(sheet: sheet, pixel: 0.65, moves: false).offset(x: 66, y: 21) }
        }
        .frame(width: 116, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .circular))
    }
}

private struct Hill: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for i in 0...24 {
            let q = Double(i) / 24
            let point = CGPoint(x: rect.width * q, y: 5 - 4 * sin(q * 4 * .pi))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }
}
