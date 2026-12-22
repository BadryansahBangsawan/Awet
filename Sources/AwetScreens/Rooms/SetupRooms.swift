import AwetCore
import AwetUI
import SwiftUI

@MainActor
enum SetupRooms {
    static func register(in registry: RoomRegistry) {
        registry.add(.setup) { SetupRoomView() }
        SetupSnapshots.register(in: registry)
    }
}
