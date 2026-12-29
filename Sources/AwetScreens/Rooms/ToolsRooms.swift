import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum ToolsRooms {
    static func register(in registry: RoomRegistry) {
        // One for as long as the registry lives: a draft of the rules survives a visit to another room.
        let model = CoolerPageModel()
        registry.add(.tools, id: "cooler", title: t("Pendingin"), icon: .fan, order: 0) { CoolerPage(model: model) }
        CoolerSnapshots.register(in: registry)
    }
}
