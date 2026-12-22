import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds search (Cmd+K): replace the placeholder. The shell draws the card and the scrim.
@MainActor
enum SearchRoom {
    static func register(in registry: RoomRegistry) {
        registry.setSearch { PlaceholderPage(title: t("Cari")).frame(height: 230) }
    }
}
