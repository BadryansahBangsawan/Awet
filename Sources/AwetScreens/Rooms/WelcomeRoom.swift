import AwetCore
import AwetUI
import SwiftUI

/// First run. The shell shows it until `preferences.onboardingDone`.
@MainActor
enum WelcomeRoom {
    static func register(in registry: RoomRegistry) {
        registry.setWelcome { WelcomeEntry() }
        registerSnapshots(in: registry)
    }
}

/// Reads the services the shell passes down.
private struct WelcomeEntry: View {
    @Environment(\.services) private var services: AppServices
    var body: some View { WelcomeHost(services: services) }
}

private struct WelcomeHost: View {
    @State private var model: WelcomeModel
    init(services: AppServices) { _model = State(initialValue: WelcomeModel(services: services)) }
    var body: some View { WelcomeView(model: model) }
}
