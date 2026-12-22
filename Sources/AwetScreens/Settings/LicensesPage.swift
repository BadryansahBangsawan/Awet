import AwetCore
import AwetUI
import SwiftUI

/// Lisensi: the code, fonts and icons of others, with their terms.
struct LicensesPage: View {
    struct Entry: Identifiable {
        var id: String { name }
        var name: String
        var use: String
        var text: String
    }

    static var entries: [Entry] {
        [
            Entry(name: "PureMac", use: t("Mesin scan dan bersih-bersih"), text: LicenseTexts.pureMac),
            Entry(name: "Sparkle", use: t("Update otomatis"), text: LicenseTexts.sparkle),
            Entry(name: "RemoveMacAI", use: t("Fitur Apple"), text: LicenseTexts.removeMacAI),
            Entry(name: "pared", use: t("Fitur Apple"), text: LicenseTexts.pared),
            Entry(name: "Schibsted Grotesk", use: t("Huruf"), text: file("fonts/OFL-SchibstedGrotesk.txt")),
            Entry(name: "Lucide", use: t("Ikon"), text: file("fonts/LICENSE-Lucide.txt")),
        ]
    }

    static func file(_ path: String) -> String {
        (try? String(contentsOf: AwetResources.url(path), encoding: .utf8)) ?? t("File lisensinya nggak ketemu")
    }

    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @State private var open: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Self.entries) { entry in card(entry) }
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Lisensi")) }
    }

    private func card(_ entry: Entry) -> some View {
        let isOpen = open == entry.name
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(isStill ? nil : Motion.card) { open = isOpen ? nil : entry.name } } label: {
                HStack(spacing: 10) {
                    Text(entry.name).font(.value).foregroundStyle(Color.ink)
                    Text(entry.use).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                    Spacer()
                    Icon(isOpen ? .chevronUp : .chevronDown, size: 16, color: .ink2)
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
            }
            .buttonStyle(AwetPress(radius: Metrics.cardRadius, hoverScale: 1))
            .accessibilityLabel(entry.name)
            .accessibilityValue(isOpen ? t("Terbuka") : t("Tertutup"))
            if isOpen {
                Text(entry.text).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding([.horizontal, .bottom], 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }
}
