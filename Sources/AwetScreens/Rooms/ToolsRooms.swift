import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum ToolsRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.tools, id: "cooler", title: t("Pendingin"), icon: .fan, order: 0) { CoolerPage() }
        CoolerSnapshots.register(in: registry)
    }
}
