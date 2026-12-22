import AwetCore
import AwetUI
import SwiftUI

/// The pages of "Bersihkan". Each model lives as long as the registry, so a tab change keeps its state.
@MainActor
enum CleanupRooms {
    static func register(in registry: RoomRegistry) {
        add(to: registry, clean: CleanModel(), twins: DuplicateModel(), map: SpaceMapModel())
        CleanupSnapshots.register(in: registry)
    }

    static func add(to registry: RoomRegistry, clean: CleanModel, twins: DuplicateModel, map: SpaceMapModel) {
        registry.add(.cleanup, id: "clean", title: t("Bisa dikuras"), icon: .brushCleaning, order: 0) {
            CleanPage(model: clean)
        }
        registry.add(.cleanup, id: "duplicates", title: t("File kembar"), icon: .copy, order: 1) {
            DuplicatesPage(model: twins)
        }
        registry.add(.cleanup, id: "map", title: t("Peta ruang"), icon: .chartPie, order: 2) {
            MapPage(model: map)
        }
    }
}
