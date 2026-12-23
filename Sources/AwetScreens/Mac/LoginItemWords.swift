import AwetCore

/// What to say when an app could not be switched on or off at login. nil when it worked.
enum LoginItemWords {
    static func problem(_ change: LoginItemChange, app: String) -> String? {
        switch change {
        case .done: nil
        case .needsPermission: t("Awet belum boleh ngatur System Events. Nyalain di Setelan Awet, bagian Izin.")
        case .onlyInSettings: t("%@ punya pembuka sendiri. Matiin di Setelan Mac yang barusan kebuka.", app)
        case .failed: t("%@ gagal diubah. Coba di Setelan Mac, bagian Item Login.", app)
        }
    }
}
