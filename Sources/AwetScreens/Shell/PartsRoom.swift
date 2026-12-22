import AwetUI
import SwiftUI

@MainActor
enum PartsRoom {
    static func register(in registry: RoomRegistry) {
        registry.snapshot("parts", size: CGSize(width: 1060, height: 960)) { PartsSheet() }
    }
}
