import AppKit

/// Reads bubbles and news out loud with VoiceOver.
@MainActor
enum Announcer {
    static func say(_ text: String) {
        guard !text.isEmpty, NSWorkspace.shared.isVoiceOverEnabled, let app = NSApp else { return }
        NSAccessibility.post(
            element: app.mainWindow ?? app as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
