import AwetCore
import AwetUI
import SwiftUI

/// One bubble of Fitur Apple. `id` is what `openAppleFeature` takes; the rest is where the design puts it.
struct AppleBubble: Identifiable {
    var id: String
    var name: String
    var icon: VesselKind
    var hint: String
    var center: CGPoint
    var radius: CGFloat

    static var all: [AppleBubble] {
        let list: [(String, String, VesselKind, String)] = [
            ("siri", "Siri", .mic, t("Buka setelan Siri")),
            ("intelligence", "Intelligence", .sparkles, t("Buka setelan Apple Intelligence")),
            ("images", t("Bikin gambar"), .image, t("Batasi pembuat gambar di Durasi Layar")),
            ("writing", t("Bantu nulis"), .penLine, t("Batasi alat tulis di Durasi Layar")),
            ("extensions", "ChatGPT", .bot, t("Atur AI dari luar Apple")),
            ("summaries", t("Notifikasi"), .bell, t("Atur ringkasan notifikasi")),
            ("mail", "Mail", .mail, t("Buka Mail, matikan ringkasan di setelannya")),
            ("predictions", t("Tebak kata"), .keyboard, t("Atur tebakan teks di setelan Keyboard")),
            ("analytics", t("Analitik"), .chartNoAxesColumn, t("Atur data yang dikirim ke Apple")),
            ("advertising", t("Iklan"), .megaphone, t("Atur iklan yang disesuaikan")),
        ]
        let radii: [CGFloat] = [61, 64, 60, 63, 61, 60, 62, 63, 61, 64]
        let drop: [CGFloat] = [-14, 16, -6, 20, -10, 12, -16, 14, -8, 18]
        return list.enumerated().map { i, item in
            AppleBubble(
                id: item.0, name: item.1, icon: item.2, hint: item.3,
                center: CGPoint(x: 70 + CGFloat(i % 5) * 136, y: (i < 5 ? 158 : 372) + drop[i]), radius: radii[i])
        }
    }

    /// The design is drawn for 684 x 524; a bigger tank spreads the bubbles and grows them a little.
    func spot(in size: CGSize) -> BubbleFloat.Spot {
        let scale = max(0.8, min(1.35, min(size.width / 684, size.height / 524)))
        return BubbleFloat.Spot(
            center: CGPoint(x: center.x * size.width / 684, y: center.y * size.height / 524), radius: (radius * scale).rounded())
    }
}

struct AppleFeaturesPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @State private var motion = BubbleFloat()

    var body: some View {
        let _ = motion.frame
        let bubbles = AppleBubble.all
        let size = roomSize
        ZStack(alignment: .topLeading) {
            Sea()
            ForEach(Array(bubbles.enumerated()), id: \.element.id) { i, bubble in
                let spot = bubble.spot(in: size)
                let away = motion.offset(i)
                Bubble(bubble.icon, color: .water, radius: spot.radius, name: bubble.name, opensOutside: true, hint: bubble.hint) {
                    motion.pop(i, still: isStill)
                    services.system.openAppleFeature(bubble.id)
                }
                .position(x: spot.center.x + away.width, y: spot.center.y + away.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): motion.point(at: point, still: isStill)
            case .ended: motion.point(at: nil, still: isStill)
            }
        }
        .onAppear { motion.appear(bubbles.map { $0.spot(in: size) }, still: isStill) }
        .onDisappear { motion.rest() }
        .onChange(of: size) { motion.resize(bubbles.map { $0.spot(in: size) }) }
        .onChange(of: isStill) { if isStill { motion.rest() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Fitur Apple"))
    }
}

/// Still water under the bubbles.
private struct Sea: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for i in 0...48 {
                let q = Double(i) / 48
                let point = CGPoint(x: size.width * q, y: 34 - 3 * sin(q * 4 * .pi))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(.waterBack))
        }
        .accessibilityHidden(true)
    }
}
