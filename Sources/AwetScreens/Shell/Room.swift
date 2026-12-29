import AwetCore
import AwetUI
import SwiftUI

/// The eight places of the main window, in rail order.
public enum Room: String, CaseIterable, Sendable, Identifiable {
    case summary, battery, cleanup, apps, setup, mac, tools, settings
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .summary: t("Ringkas")
        case .battery: t("Baterai")
        case .cleanup: t("Bersihkan")
        case .apps: t("Aplikasi")
        case .setup: t("Setup")
        case .mac: t("Mac")
        case .tools: t("Alat")
        case .settings: t("Setelan")
        }
    }
}

/// One tab of a room. A room with a single page has one tab without an icon.
public struct RoomPage: Identifiable {
    public var id: String
    /// Read each time it is drawn: the registry is filled once, the language can change later.
    let name: () -> String
    public var title: String { name() }
    public var icon: IconName?
    public var order: Int
    let content: @MainActor () -> AnyView
}

/// A named screen for `Awet --snapshot`.
public struct SnapshotScreen {
    public var name: String
    public var size: CGSize
    public let view: @MainActor () -> AnyView
}
