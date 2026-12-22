import AwetCore
import SwiftUI

private struct ServicesKey: EnvironmentKey { static let defaultValue: AppServices? = nil }
private struct RoomSizeKey: EnvironmentKey { static let defaultValue = CGSize(width: 684, height: 524) }

extension EnvironmentValues {
    /// Written by `.services(_:)`. Kept apart because SwiftUI reads a value before it writes it.
    fileprivate var storedServices: AppServices? {
        get { self[ServicesKey.self] }
        set { self[ServicesKey.self] = newValue }
    }
    /// `@Environment(\.services) private var services: AppServices`. Set by the shell; use `.services(_:)` elsewhere.
    public var services: AppServices {
        guard let services = storedServices else {
            preconditionFailure("No services in the environment. Add .services(_:) to the root view.")
        }
        return services
    }
    /// Space a room may use below the header. 684 x 524 in the smallest window; grows with it.
    public var roomSize: CGSize {
        get { self[RoomSizeKey.self] }
        set { self[RoomSizeKey.self] = newValue }
    }
}

extension View {
    public func services(_ services: AppServices) -> some View { environment(\.storedServices, services) }
}
