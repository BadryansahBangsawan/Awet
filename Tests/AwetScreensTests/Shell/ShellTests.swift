import AwetCore
import AwetUI
import SwiftUI
import Testing
@testable import AwetScreens

@MainActor
struct ShellTests {
    @Test func everyRoomHasAPage() {
        for room in Room.allCases { #expect(RoomRegistry.standard.pages[room]?.isEmpty == false, "\(room)") }
    }

    @Test func pagesSortByOrderAndReplaceById() {
        let registry = RoomRegistry()
        registry.add(.mac, id: "b", order: 2) { EmptyView() }
        registry.add(.mac, id: "a", title: "old", order: 1) { EmptyView() }
        registry.add(.mac, id: "a", title: "new", order: 1) { EmptyView() }
        #expect(registry.pages[.mac]?.map(\.id) == ["a", "b"])
        #expect(registry.pages[.mac]?.first?.title == "new")
    }

    @Test func navigatorRemembersThePageOfARoom() {
        let navigator = Navigator()
        navigator.isSearching = true
        navigator.open(.battery, page: "history")
        navigator.open(.apps, request: "com.spotify.client")
        navigator.open(.battery)
        #expect(navigator.room == .battery && navigator.page[.battery] == "history")
        #expect(navigator.request == "com.spotify.client" && !navigator.isSearching)
    }

    @Test func railShowsLiveState() async {
        let services = Demo.services()
        var state = RailState(services)
        #expect(state.level.rounded() == 64 && state.hasSand && state.updates == 3)
        _ = await services.cleanup.clean(services.cleanup.groups.filter { !$0.kind.isPersonal }.flatMap(\.items))
        state = RailState(services)
        #expect(!state.hasSand && state.detail(for: .cleanup) == "Udah bersih")
    }

    @Test func theRoomForTheCoolerSitsBeforeTheSettings() {
        #expect(Room.allCases.suffix(3) == [.mac, .tools, .settings])
        #expect(RoomRegistry.standard.pages[.tools]?.map(\.id) == ["cooler"])
        #expect(SearchCatalog.pages.contains { $0.room == .tools && $0.page == "cooler" })
    }

    /// Eight stops, 62 points apart as drawn.
    @Test func railStopsFitTheSmallestWindow() {
        let height = Metrics.windowSize.height - 16
        let stops = Room.allCases.map { Rail.y(of: $0, height: height) }
        #expect(stops == stops.sorted() && zip(stops, stops.dropFirst()).allSatisfy { $1 - $0 >= 62 })
        #expect((stops.last ?? 0) + 60 <= height)
    }

    /// The registry is filled once, the language can change at any time.
    @Test func aTabReadsItsNameEveryTime() {
        var name = "Sekarang"
        let registry = RoomRegistry()
        registry.add(.battery, title: name) { Text("") }
        name = "Now"
        #expect(registry.pages[.battery]?.first?.title == "Now")
    }
}
