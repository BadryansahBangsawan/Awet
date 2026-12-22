import AwetCore
import AwetUI
import Foundation

/// How a finding looks and what it is called.
struct RootLook {
    let name: String
    let vessel: VesselKind
    let value: String
    /// Why it is ticked or left alone, for the tip.
    let reason: String

    init(tile: RootTile, app: AppInfo) {
        let chat = AppsText.chatApps.contains(app.bundleID)
        let inside = tile.paths.map(\.pathComponents)
        let music = !inside.isEmpty && inside.allSatisfy { $0.contains("Music") }
        let pictures = !inside.isEmpty && inside.allSatisfy { $0.contains("Pictures") }
        (name, vessel) = switch tile.kind {
        case .app: (t("App"), .appWindow)
        case .cache: (t("Cache"), .fileStack)
        case .login: (chat ? t("Chat & login") : t("Login & data"), .keyRound)
        case .settings: (t("Setelan app"), .fileText)
        case .background: (t("Layanan latar"), .power)
        case .permissions: (t("Izin"), .shieldCheck)
        case .receipt: (t("Catatan instal"), .scrollText)
        case .systemExtension: (t("Ekstensi sistem"), .fingerprintPattern)
        case .shared: (t("App lain"), .usersRound)
        case .userFiles:
            music ? (t("Musik kamu"), .music) : pictures ? (t("Foto kamu"), .images) : (t("File kamu"), .folder)
        case .unclear: (t("Belum pasti"), .circleHelp)
        }
        let counted: [LeftoverKind] = [.settings, .background, .permissions, .receipt, .systemExtension]
        value = counted.contains(tile.kind) || tile.bytes == 0 ? Fmt.number(Double(tile.count)) : AppsText.bytes(tile.bytes)
        reason = Self.reason(tile, app: app, chat: chat)
    }

    private static func reason(_ tile: RootTile, app: AppInfo, chat: Bool) -> String {
        var others: [String] = []
        var own = false
        for item in tile.items {
            switch item.ownership {
            case .sharedWith(let names): others += names.filter { !others.contains($0) }
            case .usersOwn: own = true
            case .proven, .unclear: break
            }
        }
        if !others.isEmpty { return t("Dipakai juga sama %@, jadi dibiarin.", others.joined(separator: ", ")) }
        if own { return t("Ini file punya kamu, bukan punya app. Dibiarin.") }
        if !tile.sure { return t("Belum pasti punya %@. Centang kalau kamu yakin.", app.name) }
        return switch tile.kind {
        case .login:
            chat
                ? t("Isinya riwayat chat dan login. Masuk Tong Sampah, masih bisa dibalikin.")
                : t("Isinya login dan data app. Masuk Tong Sampah, masih bisa dibalikin.")
        case .background: t("Dimatiin dulu, baru file-nya dipindah.")
        case .permissions: t("Izin kamera, mikrofon dan lainnya direset. Ini nggak bisa dibalikin.")
        case .receipt: t("Catatan installer dilupakan macOS. Ini nggak bisa dibalikin.")
        case .systemExtension: t("macOS yang nyopot. Kalau masih aktif, Awet bakal bilang.")
        default: t("Pasti punya %@. Masuk Tong Sampah.", app.name)
        }
    }
}
