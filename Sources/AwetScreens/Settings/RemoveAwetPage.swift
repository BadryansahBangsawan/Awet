import AwetCore
import AwetUI
import SwiftUI

/// Copot Awet: says what goes away before it does.
struct RemoveAwetPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.settingsHooks) private var injectedHooks: (any SettingsHooks)?
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var model = SettingsModel()
    @State private var asks = false

    private var hooks: any SettingsHooks { injectedHooks ?? SystemSettingsHooks.shared }

    struct Part: Identifiable, Equatable {
        var id: String { text }
        var icon: IconName
        var text: String
    }

    /// What Awet removes itself, and what stays on the Mac.
    static func parts(canRemoveAwet: Bool) -> (gone: [Part], stays: [Part]) {
        var gone = [
            Part(icon: .plugZap, text: t("Izin baterai. Mac ngecas sampai 100% lagi")),
            Part(icon: .power, text: t("Nyala otomatis bareng Mac")),
        ]
        var stays = [
            Part(icon: .folder, text: t("File kamu dan isi Tempat Sampah")),
            Part(icon: .hardDrive, text: t("Izin Akses disk dan profil yang pernah kamu pasang: hapus di Setelan Mac")),
        ]
        let own = [
            Part(icon: .appWindow, text: t("App Awet")),
            Part(icon: .slidersHorizontal, text: t("Setelan, jadwal, dan daftar yang dilewati")),
            Part(icon: .history, text: t("Riwayat kuras")),
        ]
        if canRemoveAwet { gone = own + gone } else { stays = own + stays }
        return (gone, stays)
    }

    var body: some View {
        let canRemove = hooks.canRemoveAwet
        let parts = Self.parts(canRemoveAwet: canRemove)
        let button: String = canRemove ? t("Copot Awet") : t("Cabut izin dan lanjut")
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                list(t("Dihapus"), parts.gone, color: .floatText)
                list(canRemove ? t("Tetap ada") : t("Kamu buang sendiri atau tetap ada"), parts.stays, color: .ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if model.finishInFinder {
                Text(t("Udah. Sekarang tarik Awet.app ke Tempat Sampah.")).font(.cardTitle).foregroundStyle(Color.ink)
                PillButton(t("Tampilkan di Finder"), icon: .folderOpen, look: .card, width: 260) { hooks.revealAwet() }
            } else {
                PillButton(button, icon: .trash2, width: 260, height: 52, isBusy: model.isRemoving) { asks = true }
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .notice($model.notice)
        .modalCard(isPresented: $asks, width: 312) {
            ConfirmCard(
                icon: .trash2, title: t("Copot Awet?"),
                detail: canRemove
                    ? t("App dan catatan island masuk Tempat Sampah, setelan dan riwayat dihapus. File kamu aman.")
                    : t("Izin baterai dan nyala otomatis dicabut. App-nya kamu buang sendiri di Finder."),
                button: t("Copot"), cancel: { asks = false },
                confirm: {
                    asks = false
                    Task { await model.removeAwet(services.battery, hooks) }
                })
        }
        .roomHeader { BackHeader(title: t("Copot Awet")) }
    }

    private func list(_ title: String, _ parts: [Part], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.value).foregroundStyle(color).accessibilityAddTraits(.isHeader)
            ForEach(parts) { part in
                HStack(spacing: 10) {
                    Icon(part.icon, size: 18, color: .ink)
                    Text(part.text).font(.body13).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }
}
