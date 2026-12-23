import AwetCore
import Foundation

enum SystemSettingsDestination {
    static func fixURL(for kind: ProtectionCheck.Kind) -> URL {
        let destination: String
        switch kind {
        case .firewall:
            destination = "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall"
        case .macOSUpdate:
            destination = "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        case .fileVault:
            destination = "x-apple.systempreferences:com.apple.preference.security?FileVault"
        case .systemIntegrity:
            destination = "x-apple.systempreferences:com.apple.preference.security"
        case .diskAccess:
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .appPermissions:
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        }
        // Every destination is a fixed, valid URL string.
        return URL(string: destination) ?? URL(fileURLWithPath: "/System/Applications/System Settings.app")
    }

    static func permissionURL(for permission: MacPermission) -> URL {
        let list: String
        switch permission {
        case .disk: list = "AllFiles"
        case .accessibility: list = "Accessibility"
        case .automation: list = "Automation"
        case .calendar: list = "Calendars"
        case .camera: list = "Camera"
        case .screen: list = "ScreenCapture"
        case .location: list = "LocationServices"
        case .notifications:
            let address = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "com.awet.app")"
            return URL(string: address) ?? fixURL(for: .appPermissions)
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + list) ?? fixURL(for: .appPermissions)
    }

    /// `mail` is owned by the Mail app, not System Settings, and is handled separately.
    static let mailFeatureID = "mail"

    static func featureURL(for id: String) -> URL? {
        let destination: String
        switch id {
        case "siri", "intelligence", "chatgpt":
            destination = "x-apple.systempreferences:com.apple.Siri-Settings.extension"
        case "imagePlayground", "writingTools":
            destination = "x-apple.systempreferences:com.apple.Screen-Time-Settings.extension"
        case "notifications":
            destination = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case "keyboard":
            destination = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case "analytics":
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy_Analytics"
        case "ads":
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy_Advertising"
        default:
            return nil
        }
        return URL(string: destination)
    }
}
