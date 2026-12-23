import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// Terbaru: the running version and a way to look for a newer one.
struct UpdatePage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.settingsHooks) private var hooks: (any SettingsHooks)?
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var copied = false
    @State private var working = false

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
            HStack(spacing: 10) {
                // The updater opens its own window with progress and errors.
                if canCheck {
                    PillButton(next == nil ? t("Cek update") : t("Pasang update"), icon: next == nil ? .refreshCw : .download, width: 220) {
                        updater.check()
                    }
                }
                PillButton(
                    copied ? t("Udah disalin") : t("Salin laporan masalah"), icon: copied ? .check : .copy, look: .card, width: 220,
                    isBusy: working, action: copy)
                    .tip(t("Salin laporan masalah"), t("Isinya keadaan Awet, tanpa nama kamu, app, atau file. Nggak dikirim ke mana-mana."))
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Versi")) }
    }

    private func copy() {
        guard !copied, !working else { return }
        working = true
        Task {
            // Asking macOS for every permission can take some seconds.
            let report = await hooks?.problemReport()
            working = false
            guard let report else { return }
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(report, forType: .string)
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
