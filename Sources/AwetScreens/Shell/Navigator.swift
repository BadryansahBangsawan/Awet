import Observation
import SwiftUI

/// Which page is open. `@Environment(Navigator.self) private var navigator: Navigator`
@MainActor
@Observable
public final class Navigator {
    public private(set) var room: Room = .summary
    /// The last page of each room, so coming back lands where you left.
    public private(set) var page: [Room: String] = [:]
    public var isSearching = false
    /// Something the next page should show, such as a bundle identifier. The page clears it.
    public var request: String?

    public init() {}

    public func open(_ room: Room, page: String? = nil, request: String? = nil) {
        if let page { self.page[room] = page }
        if let request { self.request = request }
        self.room = room
        isSearching = false
    }
}
