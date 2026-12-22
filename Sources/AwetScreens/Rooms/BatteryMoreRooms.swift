import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds these pages: replace the placeholders, keep the ids.
@MainActor
enum BatteryMoreRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.battery, id: "schedule", title: t("Jadwal"), icon: .calendarClock, order: 1) {
            PlaceholderPage(title: t("Jadwal"))
        }
        registry.add(.battery, id: "history", title: t("Riwayat"), icon: .chartArea, order: 2) {
            PlaceholderPage(title: t("Riwayat"))
        }
        registry.add(.battery, id: "saver", title: t("Hemat daya"), icon: .leaf, order: 3) {
            PlaceholderPage(title: t("Hemat daya"))
        }
    }
}
