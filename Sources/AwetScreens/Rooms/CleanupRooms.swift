import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds these pages: replace the placeholders, keep the ids.
@MainActor
enum CleanupRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.cleanup, id: "clean", title: t("Bisa dikuras"), icon: .brushCleaning, order: 0) {
            PlaceholderPage(title: t("Bisa dikuras"))
        }
        registry.add(.cleanup, id: "duplicates", title: t("File kembar"), icon: .copy, order: 1) {
            PlaceholderPage(title: t("File kembar"))
        }
        registry.add(.cleanup, id: "map", title: t("Peta ruang"), icon: .chartPie, order: 2) {
            PlaceholderPage(title: t("Peta ruang"))
        }
    }
}
