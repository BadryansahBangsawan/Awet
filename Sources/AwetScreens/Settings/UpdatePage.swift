import AwetCore
import AwetUI
import SwiftUI

/// Terbaru: the running version and a way to look for a newer one.
struct UpdatePage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let updater = services.updater
        let canCheck = updater.canCheck
        let next = updater.availableVersion
        let checked: String = updater.lastChecked.map { t("Terakhir dicek %@", CleanHistoryPage.date($0)) } ?? t("Belum pernah dicek")
        CenterStage(
            title: next.map { t("Versi %@ udah ada", $0) } ?? t("Awet %@", updater.currentVersion),
            detail: next != nil
                ? t("Kamu pakai %@", updater.currentVersion) : canCheck ? checked : t("Versi ini belum bisa cek update sendiri")
        ) {
            Vessel(.refreshCw, size: 130, level: next != nil ? 20 : canCheck ? 90 : 0, color: next == nil ? .water : .float)
        } actions: {
            // The updater opens its own window with progress and errors.
            if canCheck {
                PillButton(next == nil ? t("Cek update") : t("Pasang update"), icon: next == nil ? .refreshCw : .download, width: 220) {
                    updater.check()
                }
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Versi")) }
    }
}
