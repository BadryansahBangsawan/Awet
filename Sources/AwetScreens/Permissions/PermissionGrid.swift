import AwetCore
import AwetUI
import SwiftUI

/// Every permission as an object that fills once it is given, and the button that walks through all of them.
/// The first run and Setelan show the same one.
struct PermissionGrid: View {
    let model: PermissionsModel
    let size: CGSize

    private static let gap: CGFloat = 12
    private static let columns = 5
    /// Under the tiles, for a problem and for starting Awet again.
    private static let footer: CGFloat = 40

    var body: some View {
        let tile = CGSize(
            width: ((size.width - Self.gap * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)).rounded(.down),
            height: min(220, ((size.height - Self.footer - Self.gap * 2) / 2).rounded(.down)))
        VStack(spacing: Self.gap) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile.width), spacing: Self.gap), count: Self.columns), spacing: Self.gap) {
                ForEach(model.items) { PermissionTile(item: $0, model: model, size: tile) }
                hero(tile)
            }
            foot.frame(height: Self.footer)
        }
        .frame(width: size.width, height: size.height)
        .task { await model.refresh() }
        .onReturnToApp { await model.refresh() }
        .onDisappear { model.stop() }
    }

    @ViewBuilder private func hero(_ size: CGSize) -> some View {
        if model.asking != nil {
            // The password question has its own cancel button, and nothing may come on top of it.
            HeroTile(t("Lewati"), icon: .arrowRight, size: size, isBusy: model.isInstalling) { model.skip() }
        } else if model.isComplete {
            HeroTile(t("Beres"), icon: .check, size: size) {}.allowsHitTesting(false)
        } else {
            HeroTile(t("Izinkan semua"), icon: .shieldCheck, size: size) { Task { await model.askAll() } }
        }
    }

    private var foot: some View {
        HStack(spacing: 16) {
            if let problem = model.batteryProblem {
                Text(problem)
                    .font(.awet(12, .medium))
                    .foregroundStyle(Color.floatText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440)
            }
            if let asking = model.asking, asking.isSwitch {
                Text(t("Nyalain Awet di daftarnya")).font(.note).foregroundStyle(Color.ink2)
            } else if model.needsReopen {
                PillButton(t("Buka ulang Awet"), icon: .refreshCw, height: 36) { model.reopen() }
                    .help(t("Izinnya udah ada, tinggal dipakai"))
            }
        }
    }
}

private struct PermissionTile: View {
    let item: PermissionItem
    let model: PermissionsModel
    let size: CGSize

    var body: some View {
        let state = model.state(item)
        let isAsking: Bool = model.asking == item
        let level: Double = isAsking ? 50 : state == .granted ? 88 : state == .denied ? 20 : 8
        let word: String = isAsking ? t("lagi ditanyain") : state == .granted ? t("udah diizinin") : t("belum diizinin")
        ShelfTile(
            item.title, size: size, objectSize: CGSize(width: 75, height: 75), label: "\(item.title), \(word)", hint: item.purpose,
            action: { Task { await model.ask(item) } }
        ) {
            Vessel(item.vessel, size: 75, level: level, color: state == .denied && !isAsking ? .float : .water)
        } corner: {
            if isAsking {
                Spinner(size: 18)
            } else if state == .granted {
                Icon(.check, size: 18, color: .waterText)
            }
        }
        .motion(Motion.card, value: state)
    }
}

extension PermissionItem {
    /// Given with a switch in System Settings, not with an answer to a question.
    fileprivate var isSwitch: Bool { [.mac(.disk), .mac(.accessibility), .mac(.screen)].contains(self) }

    var title: String {
        switch self {
        case .battery: t("Baterai")
        case .mac(.disk): t("Akses disk")
        case .mac(.accessibility): t("Aksesibilitas")
        case .mac(.automation): t("Otomasi")
        case .mac(.notifications): t("Notifikasi")
        case .mac(.calendar): t("Kalender")
        case .mac(.camera): t("Kamera")
        case .mac(.screen): t("Rekam layar")
        case .mac(.location): t("Lokasi")
        }
    }

    /// What Awet uses it for, in one line.
    var purpose: String {
        switch self {
        case .battery: t("Buat nyetop ngecas")
        case .mac(.disk): t("Buat nemuin sampah")
        case .mac(.accessibility): t("Buat naruh jendela di tempatnya")
        case .mac(.automation): t("Buat ngontrol app lain, misalnya musik")
        case .mac(.notifications): t("Buat ngabarin kamu")
        case .mac(.calendar): t("Buat nampilin jadwal di island")
        case .mac(.camera): t("Buat cermin di island")
        case .mac(.screen): t("Buat motret layar dari island")
        case .mac(.location): t("Buat baca nama Wi-Fi di setup")
        }
    }

    var vessel: VesselKind {
        switch self {
        case .battery: .plugZap
        case .mac(.disk): .hardDrive
        case .mac(.accessibility): .appWindow
        case .mac(.automation): .slidersHorizontal
        case .mac(.notifications): .bell
        case .mac(.calendar): .calendarDays
        case .mac(.camera): .camera
        case .mac(.screen): .laptop
        case .mac(.location): .mapPin
        }
    }
}
