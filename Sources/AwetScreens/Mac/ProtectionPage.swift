import AwetCore
import AwetUI
import SwiftUI

/// What one protection check looks like and says.
struct ProtectionCopy: Equatable {
    var title: String
    var kind: VesselKind
    var level: Double
    /// Empty when there is nothing to do.
    var button: String
    var hint: String
    /// Shown under the title.
    var word = ""

    var needsAttention: Bool { level > 0 && level < 50 }

    init(_ check: ProtectionCheck) {
        level = check.state == .good ? 90 : check.state == .attention ? 20 : 0
        let off = check.state == .attention
        var fix = ""
        switch check.kind {
        case .firewall:
            (title, kind) = (t("Firewall"), .shieldAlert)
            fix = t("Nyalakan")
            hint = off ? t("Firewall mati, sambungan masuk nggak disaring") : t("Nyaring sambungan yang masuk ke Mac")
        case .macOSUpdate:
            (title, kind) = (check.detail.isEmpty ? t("Update macOS") : check.detail, .timerReset)
            fix = t("Tahan dulu")
            hint = off ? t("Ada update macOS yang bakal dipasang") : t("macOS udah paling baru")
        case .fileVault:
            (title, kind) = ("FileVault", .lock)
            fix = t("Nyalakan")
            hint = off ? t("Isi disk belum dikunci") : t("Isi disk dikunci")
        case .systemIntegrity:
            (title, kind) = (check.state == .good ? t("Sistem terkunci") : off ? t("Sistem terbuka") : "SIP", .fingerprintPattern)
            fix = t("Cek")
            hint = t("SIP ngelindungin file sistem macOS")
        case .diskAccess:
            (title, kind) = (t("Akses disk"), .hardDrive)
            fix = t("Izinkan")
            hint = off ? t("Awet belum boleh baca semua folder, jadi hasil bersih-bersih kurang lengkap") : t("Awet boleh baca semua folder")
        case .appPermissions:
            (title, kind) = (t("Izin app"), .camera)
            fix = t("Cek")
            hint = t("Siapa yang boleh pakai kamera, mic, dan file kamu")
        }
        switch check.state {
        case .good: button = ""
        case .attention: button = fix
        case .unknown:
            button = t("Cek")
            hint = t("Belum kebaca. Cek sendiri di Setelan Mac.")
        }
        if check.kind == .appPermissions {
            word = check.detail
        } else if !check.detail.isEmpty && check.kind != .macOSUpdate {
            hint += " · " + check.detail
        }
    }
}

struct ProtectionPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var loaded = false

    var body: some View {
        let checks: [ProtectionCheck] = services.system.protection
        Group {
            if !checks.isEmpty {
                grid(checks)
            } else if loaded {
                StateMessage.failed(t("Belum bisa ngecek pengaman Mac")) { Task { await refresh() } }
            } else {
                Spinner(size: 32).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await refresh() }
        .onReturnToApp { await refresh() }
    }

    private func refresh() async {
        await services.system.refreshProtection()
        loaded = true
    }

    private func grid(_ checks: [ProtectionCheck]) -> some View {
        let size = CGSize(width: ((roomSize.width - 24) / 3).rounded(.down), height: min(256, ((roomSize.height - 12) / 2).rounded(.down)))
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(size.width), spacing: 12), count: 3), spacing: 12) {
            ForEach(checks) { check in tile(check, size: size) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func tile(_ check: ProtectionCheck, size: CGSize) -> some View {
        let copy = ProtectionCopy(check)
        let open = {
            if check.kind == .diskAccess, check.state != .good { Task { await services.askDisk() } } else { services.system.fix(check.kind) }
        }
        let state: String = check.state == .good ? t("aman") : check.state == .attention ? t("perlu dicek") : t("belum kebaca")
        return ShelfTile(
            copy.title, word: copy.word, size: size, objectSize: CGSize(width: 126, height: 126),
            label: check.kind == .appPermissions && !copy.word.isEmpty ? "\(copy.title), \(copy.word)" : "\(copy.title), \(state)",
            hint: copy.hint, action: open
        ) {
            Vessel(copy.kind, size: 126, level: copy.level, color: copy.needsAttention ? .float : .water)
        } corner: {
            // A number of apps is nothing that passes or fails.
            if check.state == .good && check.kind != .appPermissions { Icon(.check, size: 20, color: .waterText) }
        } footer: {
            if !copy.button.isEmpty {
                PillButton(copy.button, look: check.state == .attention ? .primary : .card, height: 32, action: open)
            }
        }
    }
}
