import AwetUI
import SwiftUI

struct RoomHeaderKey: PreferenceKey {
    struct Box { let view: AnyView }
    static let defaultValue: Box? = nil
    static func reduce(value: inout Box?, nextValue: () -> Box?) { value = nextValue() ?? value }
}

extension View {
    /// Replaces the tabs in the header row, 36 high, while this view is on screen.
    public func roomHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        preference(key: RoomHeaderKey.self, value: RoomHeaderKey.Box(view: AnyView(header())))
    }
}
