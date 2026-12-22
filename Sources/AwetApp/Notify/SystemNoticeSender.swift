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
    private let onOpen: (NoticeKind) -> Void

    init?(onOpen: @escaping (NoticeKind) -> Void) {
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
        let request = UNNotificationRequest(identifier: notice.kind.rawValue, content: content, trigger: nil)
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
        guard let kind = NoticeKind(rawValue: response.notification.request.identifier) else { return }
        await MainActor.run { onOpen(kind) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
