import AwetCore
import AwetUI
import SwiftUI

/// Content of the search card (Cmd+K). The shell draws the card and the scrim.
@MainActor
enum SearchRoom {
    static func register(in registry: RoomRegistry) {
        registry.setSearch { SearchCard() }
        registerSnapshots(in: registry)
    }
}
