import AwetCore
import Foundation

/// Words and small numbers shared by the pages of the room.
enum AppsText {
    /// Apps whose data is mostly conversations, so the tile says so.
    static let chatApps: Set<String> = [
        "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.hnc.Discord",
        "com.tinyspeck.slackmacgap", "org.whispersystems.signal-desktop", "com.facebook.archon", "jp.naver.line.mac",
        "com.apple.MobileSMS", "com.microsoft.teams2", "us.zoom.xos", "com.viber.osx", "com.tencent.xinWeChat",
    ]

    /// Sizes of apps and their parts keep two decimals under 10 GB, as the design shows them.
    static func size(_ bytes: Int64) -> (value: String, unit: String) {
        bytes >= 1_000_000_000 && bytes < 10_000_000_000 ? (Fmt.number(Double(bytes) / 1e9, digits: 2), "GB") : Fmt.size(bytes)
    }
    static func bytes(_ bytes: Int64) -> String { let s = size(bytes); return "\(s.value) \(s.unit)" }

    /// Long names are cut in the middle so a button keeps its air.
    static func short(_ name: String, limit: Int = 32) -> String {
        name.count <= limit ? name : "\(name.prefix(limit / 2))\u{2026}\(name.suffix(limit / 2 - 1))"
    }

    static func lastOpened(_ date: Date?, now: Date) -> String {
        guard let date else { return t("Belum tau") }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case ..<1: t("Hari ini")
        case 1: t("Kemarin")
        case 2..<7: t("%ld hari lalu", days)
        case 7..<30: t("%ld minggu lalu", days / 7)
        case 30..<365: t("%ld bulan lalu", days / 30)
        default: t("%ld tahun lalu", days / 365)
        }
    }

    /// Level of an object that holds a share of something. Empty reads as "off", so any content shows some water.
    static func level(_ bytes: Int64?, of total: Int64) -> Double {
        guard let bytes, bytes > 0 else { return 0 }
        return 26 + 66 * min(1, Double(bytes) / Double(max(1, total)))
    }
}
