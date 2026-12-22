import AwetCore
import Foundation
import UserNotifications
import os

@MainActor
protocol NoticeSender: AnyObject {
    /// Shows the permission question, only the first time.
    func requestPermission()
    /// Asks for permission if it was never asked, then shows the notice.
    func send(_ notice: Notice)
}

/// Notification Center. It exists only for an app bundle: anywhere else the framework raises on first use.
@MainActor
final class SystemNoticeSender: NSObject, NoticeSender {
    private let center: UNUserNotificationCenter
    private let onOpen: (NoticeKind, String?) -> Void

    init?(onOpen: @escaping (NoticeKind, String?) -> Void) {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return nil }
        center = UNUserNotificationCenter.current()
        self.onOpen = onOpen
        super.init()
        center.delegate = self
    }

    func requestPermission() {
        Task { [center] in await Self.authorize(center) }
    }

    func send(_ notice: Notice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        // The identifier is all a click brings back: the kind, and what it is about.
        let identifier = [notice.kind.rawValue, notice.subject].compactMap { $0 }.joined(separator: "|")
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        Task { [center] in
            guard await Self.authorize(center) else { return }
            do { try await center.add(request) } catch { Self.log(error) }
        }
    }

    @discardableResult
    nonisolated private static func authorize(_ center: UNUserNotificationCenter) async -> Bool {
        do { return try await center.requestAuthorization(options: [.alert, .sound]) } catch {
            log(error)
            return false
        }
    }

    nonisolated private static func log(_ error: Error) {
        Logger(subsystem: "com.awet.app", category: "notify").error("\(error.localizedDescription, privacy: .public)")
    }
}

extension SystemNoticeSender: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let parts = response.notification.request.identifier.split(separator: "|", maxSplits: 1).map(String.init)
        guard let kind = parts.first.flatMap(NoticeKind.init) else { return }
        await MainActor.run { onOpen(kind, parts.count > 1 ? parts[1] : nil) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
