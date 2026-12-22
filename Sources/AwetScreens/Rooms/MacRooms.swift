import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds these pages: replace the placeholders, keep the ids.
@MainActor
enum MacRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.mac, id: "performance", title: t("Kinerja"), icon: .gauge, order: 0) {
            PlaceholderPage(title: t("Kinerja"))
        }
        registry.add(.mac, id: "protection", title: t("Pengaman"), icon: .shieldCheck, order: 1) {
            PlaceholderPage(title: t("Pengaman"))
        }
        registry.add(.mac, id: "apple", title: t("Fitur Apple"), icon: .sparkles, order: 2) {
            PlaceholderPage(title: t("Fitur Apple"))
        }
    }
}
