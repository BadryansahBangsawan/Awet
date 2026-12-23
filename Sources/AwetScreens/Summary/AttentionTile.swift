import AwetCore
import AwetUI
import SwiftUI

struct AttentionTile: View {
    let item: AttentionItem
    let width: CGFloat
    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator

    var body: some View {
        switch item {
        case .updates(let apps): updates(apps)
        case .rule(let rule, let isActive):
            tile(
                "\(rule.limit)%  →  \(Fmt.clock(minute: isActive ? rule.endMinute : rule.goalMinute))", .calendarClock, 88, .water,
                hint: isActive ? t("Aturan ini lagi jalan") : t("Aturan berikutnya")
            ) { navigator.open(.battery, page: "schedule") }
        case .protection(let check): protection(check)
        case .helperMissing:
            tile(t("Izin baterai"), .plugZap, 20, .float, hint: t("Biar Awet bisa nyetop ngecas")) { navigator.open(.battery, page: "now") }
        case .cutoffFailed:
            tile(t("Masih ngecas"), .shieldAlert, 20, .float, hint: t("Batasnya belum nahan")) { navigator.open(.battery, page: "now") }
        case .tapClosed:
            tile(t("Keran baterai ketutup"), .batteryMedium, 20, .float, hint: t("Klik buat buka, biar baterainya diisi lagi")) {
                Task { await services.battery.setMode(.normal) }
            }
        case .diskAccess:
            tile(t("Akses disk"), .lock, 20, .float, hint: t("Biar Awet bisa nemuin sampah")) { navigator.open(.settings, page: "permissions") }
        case .health(let percent):
            tile("\(Fmt.number(percent))%", .batteryMedium, percent, .water, hint: t("Kesehatan baterai")) { navigator.open(.battery, page: "history") }
        case .snapshots(let count):
            tile("\(count) snapshot", .history, 46, .sand2, hint: t("Cadangan lokal macOS, bisa dihapus")) { navigator.open(.mac, page: "performance") }
        case .allUpToDate:
            tile(t("App udah terbaru"), .checkCheck, 88, .water, hint: "") { navigator.open(.apps, page: "updates") }
        }
    }

    private var size: CGSize { CGSize(width: width, height: 120) }

    private func tile(
        _ title: String, _ kind: VesselKind, _ level: Double, _ color: Color, hint: String, action: @escaping () -> Void
    ) -> some View {
        ShelfTile(title, size: size, objectSize: CGSize(width: 69, height: 69), hint: hint, action: action) {
            Vessel(kind, size: 69, level: level, color: color)
        }
    }

    private func updates(_ apps: [AppInfo]) -> some View {
        let shown: [AppInfo] = Array(apps.prefix(3))
        let levels: [Double] = [55, 46, 62]
        let jars: CGFloat = CGFloat(shown.count) * 62 + CGFloat(shown.count - 1) * 9
        return ShelfTile(
            t("%@ update", "\(apps.count)"), size: size, objectSize: CGSize(width: jars, height: 62),
            label: t("%@ app punya versi baru", "\(apps.count)"), hint: shown.map(\.name).joined(separator: ", "),
            action: { navigator.open(.apps, page: "updates") }
        ) {
            HStack(spacing: 9) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, app in
                    Jar(bundleID: app.bundleID, url: app.url, size: 62, level: levels[i])
                }
            }
        }
    }

    @ViewBuilder private func protection(_ check: ProtectionCheck) -> some View {
        let kind: VesselKind = check.kind.vessel
        if check.kind == .firewall {
            ShelfTile(
                t("Firewall"), size: size, objectSize: CGSize(width: 69, height: 69), cornerAt: .tube, hint: t("Belum nyala"),
                action: { navigator.open(.mac, page: "protection") }
            ) {
                Vessel(kind, size: 69, level: 20, color: .float)
            } corner: {
                // macOS asks for the change in System Settings; the switch follows once it is done there.
                TubeSwitch(isOn: false, label: t("Firewall")) { _ in services.system.fix(.firewall) }
            }
        } else {
            tile(check.detail.isEmpty ? check.kind.title : check.detail, kind, 20, .float, hint: check.kind.title) {
                navigator.open(.mac, page: "protection")
            }
        }
    }
}

extension ProtectionCheck.Kind {
    var vessel: VesselKind {
        switch self {
        case .firewall: .shieldAlert
        case .macOSUpdate: .timerReset
        case .fileVault: .lock
        case .systemIntegrity: .fingerprintPattern
        case .diskAccess: .hardDrive
        case .appPermissions: .camera
        }
    }
    var title: String {
        switch self {
        case .firewall: t("Firewall")
        case .macOSUpdate: t("Update macOS")
        case .fileVault: t("FileVault")
        case .systemIntegrity: t("Sistem terkunci")
        case .diskAccess: t("Akses disk")
        case .appPermissions: t("Izin app")
        }
    }
}
