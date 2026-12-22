import AwetCore
import AwetUI
import SwiftUI

/// Owned by the agent that builds the first run: call `registry.setWelcome { ... }`. Without it the shell opens directly.
@MainActor
enum WelcomeRoom {
    static func register(in registry: RoomRegistry) {
    }
}
