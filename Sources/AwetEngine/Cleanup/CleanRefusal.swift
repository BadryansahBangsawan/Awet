import AwetCore

/// Why the engine left a path where it is.
enum CleanRefusal: Equatable, Sendable {
    case appIsOpen(String)
    case deleteFailed(String)
    case excluded
    case inUse(String)
    case justWritten
    case needsAdmin
    case notCleanable
    case notInLastScan
    case outsideAllowedFolders
    case protectedByMacOS
    case sessionIsOpen
    case stillInUse
    case trashFailed(String)

    var text: String {
        switch self {
        case .appIsOpen(let app): return t("Tutup %@ dulu supaya ini bisa dibersihkan.", app)
        case .deleteFailed(let detail): return t("Gagal dihapus: %@", detail)
        case .excluded: return t("Folder ini ada di daftar kecualian.")
        case .inUse(let program): return t("Lagi dipakai %@, jadi ditinggal dulu.", program)
        case .justWritten: return t("Baru aja ada yang nulis di sini. Coba lagi 10 menit lagi.")
        case .needsAdmin: return t("Butuh izin admin buat dihapus.")
        case .notCleanable: return t("Awet nggak membersihkan yang ini.")
        case .notInLastScan: return t("Belum ada di hasil scan terakhir. Scan ulang dulu.")
        case .outsideAllowedFolders: return t("Di luar folder yang boleh dibersihkan Awet.")
        case .protectedByMacOS: return t("Dilindungi macOS, jadi nggak bisa dihapus.")
        case .sessionIsOpen: return t("Sesi ini masih terbuka. Tutup dulu, lalu scan ulang.")
        case .stillInUse: return t("Masih dipakai atau belum berumur 3 hari.")
        case .trashFailed(let detail): return t("Gagal dipindah ke Tong Sampah: %@", detail)
        }
    }
}
