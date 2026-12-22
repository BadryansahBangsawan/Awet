import AwetCore
import AwetUI
import SwiftUI

/// Izin baterai: the helper that stops charging, installed or not.
struct BatteryPermissionPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var model = SettingsModel()
    @State private var asksRemove = false

    var body: some View {
        content
            .frame(width: roomSize.width, height: roomSize.height)
            .notice($model.notice)
            .modalCard(isPresented: $asksRemove, width: 312) {
                ConfirmCard(
                    icon: .powerOff, title: t("Cabut izin baterai?"),
                    detail: t("Batas cas berhenti jalan. Mac bakal ngecas sampai 100% lagi."), button: t("Cabut"),
                    cancel: { asksRemove = false },
                    confirm: {
                        asksRemove = false
                        Task { await model.removeHelper(services.battery) }
                    })
            }
            .roomHeader { BackHeader(title: t("Izin baterai")) }
    }

    @ViewBuilder private var content: some View {
        if let status = services.battery.status {
            switch status.phase {
            case .unsupported:
                StateMessage(.plugZap, level: 0, title: t("Mac ini nggak bisa diatur cas-nya"))
            case .helperMissing where !services.battery.isHelperInstalled:
                CenterStage(title: t("Izin baterai belum dipasang"), detail: t("Butuh sekali password admin, buat nyetop ngecas di batas kamu")) {
                    Vessel(.plugZap, size: 130, level: 20, color: .float)
                } actions: {
                    PillButton(t("Pasang"), icon: .plugZap, width: 220, isBusy: model.isChangingHelper) {
                        Task { await model.installHelper(services.battery) }
                    }
                }
            case _ where services.battery.helperUpdateAvailable:
                CenterStage(
                    title: t("Izin baterai perlu diperbarui"),
                    detail: t("Awet udah versi baru, pembantu baterainya belum. Butuh sekali password admin.")
                ) {
                    Vessel(.plugZap, size: 130, level: 50)
                } actions: {
                    PillButton(t("Perbarui"), icon: .refreshCw, width: 220, isBusy: model.isChangingHelper) {
                        Task { await model.installHelper(services.battery) }
                    }
                }
            default:
                CenterStage(title: t("Izin baterai terpasang"), detail: t("Awet bisa nyetop ngecas di batas kamu")) {
                    Vessel(.plugZap, size: 130, level: 90)
                } actions: {
                    PillButton(t("Cabut izin"), icon: .powerOff, look: .card, width: 220, isBusy: model.isChangingHelper) {
                        asksRemove = true
                    }
                }
            }
        } else {
            VStack(spacing: 12) {
                Spinner(size: 32)
                Text(t("Lagi ngecek baterai")).font(.note).foregroundStyle(Color.ink2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
