import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum SummaryRoom {
    static func register(in registry: RoomRegistry) {
        registry.add(.summary) { PlaceholderPage(title: t("Ringkas")) }
        registry.snapshot("ringkas-baterai", room: .summary)
    }
}
