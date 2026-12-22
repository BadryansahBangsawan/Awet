import AwetCore
import AwetUI
import SwiftUI

/// Bahasa: follow the Mac, Indonesian or English.
struct LanguagePage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let width: CGFloat = ((roomSize.width - 24) / 3).rounded(.down)
        VStack(spacing: 20) {
            HStack(spacing: 12) {
                choice(nil, .laptop, width: width)
                choice("id", .languages, width: width)
                choice("en", .languages, width: width)
            }
            Text(t("Berlaku setelah Awet dibuka lagi")).font(.note).foregroundStyle(Color.ink2)
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Bahasa")) }
    }

    private func choice(_ code: String?, _ kind: VesselKind, width: CGFloat) -> some View {
        let on = services.preferences.language == code
        let name = SettingsText.language(code)
        return ShelfTile(
            name, size: CGSize(width: width, height: 200), objectSize: CGSize(width: 126, height: 126),
            label: on ? t("%@, dipakai", name) : name, action: { services.preferences.language = code }
        ) {
            Vessel(kind, size: 126, level: on ? 90 : 0)
        } corner: {
            if on { Icon(.check, size: 20, color: .waterText) }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
