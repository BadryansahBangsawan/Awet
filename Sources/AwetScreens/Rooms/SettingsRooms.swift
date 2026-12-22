import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds Settings: replace the placeholder. Inner pages use `.roomHeader`.
@MainActor
enum SettingsRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.settings) { PlaceholderPage(title: t("Setelan")) }
    }
}
