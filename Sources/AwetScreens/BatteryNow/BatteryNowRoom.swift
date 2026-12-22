import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum BatteryNowRoom {
    static func register(in registry: RoomRegistry) {
        registry.add(.battery, id: "now", title: t("Sekarang"), icon: .batteryCharging) { PlaceholderPage(title: t("Sekarang")) }
        registry.snapshot("baterai", room: .battery, page: "now")
    }
}
