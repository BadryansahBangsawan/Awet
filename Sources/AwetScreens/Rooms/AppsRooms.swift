import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds these pages: replace the placeholders, keep the ids.
@MainActor
enum AppsRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.apps, id: "installed", title: t("Terpasang"), icon: .layoutGrid, order: 0) {
            PlaceholderPage(title: t("Terpasang"))
        }
        registry.add(.apps, id: "updates", title: t("Update"), icon: .refreshCw, order: 1) {
            PlaceholderPage(title: t("Update"))
        }
        registry.add(.apps, id: "leftovers", title: t("Sisa app"), icon: .ghost, order: 2) {
            PlaceholderPage(title: t("Sisa app"))
        }
    }
}
