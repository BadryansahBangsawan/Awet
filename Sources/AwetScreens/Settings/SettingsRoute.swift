import SwiftUI

/// Where a search result or the island wants to go: an inner page, or one tile of the home page.
struct SettingsRoute: Equatable {
    /// Settings that live on the home page itself and are pointed out there.
    enum Tile: String { case launch, notifications, sounds, appearance }

    var page = "main"
    var tile: Tile?

    /// Nil when the request is meant for another room.
    init?(_ request: String) {
        if request == "mascot" {
            page = "mascot"
            return
        }
        guard request.hasPrefix("settings.") else { return nil }
        let name = String(request.dropFirst("settings.".count))
        tile = Tile(rawValue: name)
        switch name {
        case "mascot", "island", "language", "excluded", "history", "uninstall": page = name
        case "islandBehaviour": page = "behaviour"
        case "cleanSchedule": page = "schedule"
        case "batteryAccess": page = "battery"
        case "permissions", "diskAccess": page = "permissions"
        case "version": page = "update"
        default: break
        }
    }
}

private struct SettingsRouter: ViewModifier {
    @Environment(Navigator.self) private var navigator: Navigator

    func body(content: Content) -> some View {
        content
            .onAppear(perform: follow)
            .onChange(of: navigator.request) { follow() }
    }

    private func follow() {
        guard let request = navigator.request, let route = SettingsRoute(request) else { return }
        // A tile stays requested until the home page has shown it.
        if route.tile == nil { navigator.request = nil }
        navigator.open(.settings, page: route.page)
    }
}

extension View {
    /// Every Setelan page needs this: the request can arrive while any of them is open.
    func followsSettingsRequests() -> some View { modifier(SettingsRouter()) }
}
