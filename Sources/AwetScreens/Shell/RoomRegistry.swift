import AwetCore
import AwetUI
import SwiftUI

/// Rooms add their pages here, each from its own file in `Rooms/`. The shell never names a page.
@MainActor
public final class RoomRegistry {
    public private(set) var pages: [Room: [RoomPage]] = [:]
    public private(set) var snapshots: [SnapshotScreen] = []
    private(set) var searchCard: (@MainActor () -> AnyView)?
    private(set) var welcome: (@MainActor () -> AnyView)?

    public init() {}

    /// Every room of the app.
    public static let standard: RoomRegistry = {
        let registry = RoomRegistry()
        SummaryRoom.register(in: registry)
        BatteryNowRoom.register(in: registry)
        BatteryMoreRooms.register(in: registry)
        CleanupRooms.register(in: registry)
        AppsRooms.register(in: registry)
        SetupRooms.register(in: registry)
        MacRooms.register(in: registry)
        ToolsRooms.register(in: registry)
        SettingsRooms.register(in: registry)
        SearchRoom.register(in: registry)
        WelcomeRoom.register(in: registry)
        PanelRoom.register(in: registry)
        PartsRoom.register(in: registry)
        return registry
    }()

    /// Adds a page. Tabs appear by `order`, whatever file registers first. An existing id is replaced.
    public func add<Content: View>(
        _ room: Room, id: String = "main", title: @autoclosure @escaping () -> String = "", icon: IconName? = nil, order: Int = 0,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        var list = (pages[room] ?? []).filter { $0.id != id }
        list.append(RoomPage(id: id, name: title, icon: icon, order: order) { AnyView(content()) })
        pages[room] = list.sorted { $0.order < $1.order }
    }

    /// Content of the search card (Cmd+K). The shell draws the card around it.
    public func setSearch<Content: View>(@ViewBuilder _ content: @escaping @MainActor () -> Content) {
        searchCard = { AnyView(content()) }
    }

    /// First run. Shown over the whole window until `preferences.onboardingDone`.
    public func setWelcome<Content: View>(@ViewBuilder _ content: @escaping @MainActor () -> Content) {
        welcome = { AnyView(content()) }
    }

    /// A snapshot of the whole window, open at a page.
    public func snapshot(
        _ name: String, room: Room, page: String? = nil, request: String? = nil, searching: Bool = false,
        size: CGSize = Metrics.windowSize,
        services: @escaping @MainActor () -> AppServices = { Demo.services() }
    ) {
        snapshot(name, size: size) { [unowned self] in
            let navigator = Navigator()
            navigator.open(room, page: page, request: request)
            navigator.isSearching = searching
            return ShellView(services: services(), registry: self, navigator: navigator, isSnapshot: true)
        }
    }

    /// A snapshot of any view.
    public func snapshot<Content: View>(
        _ name: String, size: CGSize = Metrics.windowSize, @ViewBuilder view: @escaping @MainActor () -> Content
    ) {
        snapshots.removeAll { $0.name == name }
        snapshots.append(SnapshotScreen(name: name, size: size) { AnyView(view()) })
    }
}
