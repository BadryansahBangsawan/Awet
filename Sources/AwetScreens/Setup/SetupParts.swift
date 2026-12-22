import AwetCore
import AwetUI
import SwiftUI

/// The symbol of a setup. Setups store SF Symbol names; the design draws open lines, so two are mapped to our icons.
struct SetupSymbol: View {
    let name: String
    var size: CGFloat = 20
    var color: Color = .ink

    static let choices = [
        "chevron.left.forwardslash.chevron.right", "graduationcap", "wrench.and.screwdriver", "video", "square.grid.2x2",
        "house", "briefcase", "music.note", "gamecontroller", "paintbrush", "moon", "cart",
    ]

    static func title(_ name: String) -> String {
        switch name {
        case "chevron.left.forwardslash.chevron.right": t("Kode")
        case "graduationcap": t("Kuliah")
        case "wrench.and.screwdriver": t("Bengkel")
        case "video": t("Video")
        case "house": t("Rumah")
        case "briefcase": t("Kerja")
        case "music.note": t("Musik")
        case "gamecontroller": t("Game")
        case "paintbrush": t("Desain")
        case "moon": t("Malam")
        case "cart": t("Belanja")
        default: t("Kotak")
        }
    }

    var body: some View {
        Group {
            switch name {
            case "chevron.left.forwardslash.chevron.right": Icon(.codeXml, size: size, color: color)
            case "wrench.and.screwdriver": Icon(.wrench, size: size, color: color)
            default:
                Image(systemName: name == "graduationcap" ? "book" : name)
                    .resizable().scaledToFit().foregroundStyle(color)
                    .frame(width: size, height: size * 0.85)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The object of one tile or item, standing on the floor of its box.
struct SetupObject: View {
    let kind: SetupGroup.Kind
    var size: CGFloat = 58
    var level: Double = 60
    var color: Color = .water

    var body: some View {
        Group {
            switch kind {
            case .app(let app): Jar(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: size, level: level)
            case .terminal:
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.16, style: .circular).fill(color)
                    Icon(.terminal, size: size * 0.62, color: .onWater)
                }
                .frame(width: size * 0.9, height: size * 0.83)
                .frame(width: size, height: size, alignment: .bottom)
            case .folder: Vessel(.folderCode, size: size, level: level, color: .sand2)
            case .file: Vessel(.fileText, size: size, level: level, color: .sand2)
            case .web: Vessel(.circle, size: size, level: level).overlay { Icon(.appWindow, size: size * 0.42) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Setup logos floating on the water of a dark pool.
struct SetupPool: View {
    var apps: [AppReference]
    var level: Double
    var logoSize: CGFloat = 52
    var lifted = false
    var radius: CGFloat = 16

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let y = h - level * (h - 36) / 100
            let shown = Array(apps.prefix(max(1, min(3, Int(w / (logoSize * 1.2))))))
            let gap = (w - CGFloat(shown.count) * logoSize) / CGFloat(shown.count + 1)
            ZStack(alignment: .topLeading) {
                SetupWater(y: y - 4, flipped: false).fill(Color.waterBack)
                SetupWater(y: y, flipped: true).fill(Color.water)
                ForEach(Array(shown.enumerated()), id: \.element.bundleID) { k, app in
                    AppIcon(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: logoSize)
                        .offset(
                            x: gap + CGFloat(k) * (logoSize + gap),
                            y: y - logoSize * 0.68 + (k % 2 == 1 ? 5 : 0) - (lifted ? 5 : 0))
                }
                SetupWater(y: y, flipped: true).fill(Color.water.opacity(0.62))
            }
        }
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
        .motion(Motion.water, value: level)
        .motion(Motion.snap, value: lifted)
        .accessibilityHidden(true)
    }
}

/// Two still periods across the width, as the water of the other tanks.
struct SetupWater: Shape {
    var y: CGFloat
    var flipped: Bool
    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let sign: CGFloat = flipped ? 1 : -1
        for i in 0...48 {
            let q = CGFloat(i) / 48
            let point = CGPoint(x: rect.width * q, y: y + sign * 3 * sin(q * 4 * .pi))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }
}

/// A short line at the bottom of the room, with one way out.
struct SetupToast: View {
    let text: String
    var button: String = ""
    var action: () -> Void = {}
    var body: some View {
        HStack(spacing: 14) {
            Text(text).font(.body13).foregroundStyle(Color.ink).lineLimit(3)
            if !button.isEmpty { PillButton(button, look: .primary, height: 32, action: action) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 24, style: .circular))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }
}
