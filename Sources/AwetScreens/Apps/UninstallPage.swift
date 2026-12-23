import AwetCore
import AwetUI
import SwiftUI

/// The app is a plant, what it leaves behind are its roots in three soil layers.
struct UninstallPage: View {
    let model: AppsModel
    let uninstall: UninstallModel
    @Environment(\.openURL) private var openURL: OpenURLAction

    @State private var shownTile: RootTile?
    @State private var showsReasons = false
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    private var app: AppInfo { uninstall.app }

    var body: some View {
        VStack(spacing: Metrics.gap) {
            header
            SoilView(
                uninstall: uninstall, size: CGSize(width: roomSize.width, height: roomSize.height - 112),
                showPaths: { shownTile = $0 }, showReasons: { showsReasons = true })
            footer
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
        .task { await uninstall.load() }
        .modalCard(isPresented: Binding(get: { shownTile != nil }, set: { if !$0 { shownTile = nil } }), width: 440) {
            if let tile = shownTile {
                PathList(
                    title: RootLook(tile: tile, app: app).name, detail: RootLook(tile: tile, app: app).reason,
                    rows: tile.paths.map { ($0, "") }, reveal: services.spaceMap.reveal, close: { shownTile = nil })
            }
        }
        .modalCard(isPresented: $showsReasons, width: 440) {
            PathList(
                title: t("Yang belum kecabut"), detail: reasonsDetail, rows: reasonRows,
                reveal: services.spaceMap.reveal, close: { showsReasons = false })
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Metrics.gap) {
            RoundButton(.chevronLeft, label: t("Kembali"), detail: "Esc") { model.closeUninstall() }
                .keyboardShortcut(.cancelAction)
                // With a card open, Escape belongs to the card.
                .disabled(uninstall.phase == .removing || shownTile != nil || showsReasons)
            Spacer(minLength: 0)
            HStack(spacing: 9) {
                Text(app.name).font(.value).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                if uninstall.plan != nil {
                    Text(AppsText.bytes(uninstall.result == nil ? uninstall.selectedBytes : app.totalBytes ?? uninstall.selectedBytes))
                        .font(.value).foregroundStyle(Color.ink2)
                        .contentTransition(.numericText())
                        .fixedSize()
                }
            }
            .motion(Motion.snap, value: uninstall.selectedBytes)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing.frame(minWidth: 36, alignment: .trailing)
        }
        .frame(height: 36)
    }

    @ViewBuilder private var trailing: some View {
        switch uninstall.outcome {
        case .clean:
            roundMark(.check, color: .water, label: t("Beres"))
        case .partial:
            roundMark(.triangleAlert, color: .float, label: t("Masih ada sisa"))
        case .failed:
            roundMark(.x, color: .float, label: t("Gagal dicabut"))
        case nil:
            if !services.cleanup.hasDiskAccess, uninstall.phase != .removing {
                PillButton(
                    services.diskNeedsReopen ? t("Buka ulang Awet") : t("Akses disk"), icon: .lock, look: .card, height: 36
                ) { Task { await services.askDisk() } }
                    .help(t("Tanpa akses disk penuh, sebagian sisa nggak kelihatan"))
            } else if !app.isProtected, model.isRunning(app.bundleID) {
                HStack(spacing: 6) {
                    Circle().fill(Color.float).frame(width: 7, height: 7)
                    Text(t("Lagi jalan")).font(.tab).foregroundStyle(Color.ink)
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(Color.card, in: Capsule(style: .circular))
                .tip(t("%@ masih jalan", app.name), t("Awet tutup dulu sebelum nyabut"))
                .accessibilityElement(children: .combine)
            } else {
                Color.clear.frame(width: 36, height: 36)
            }
        }
    }

    private func roundMark(_ icon: IconName, color: Color, label: String) -> some View {
        Button { model.closeUninstall() } label: {
            Icon(icon, size: 17, color: .onWater)
                .frame(width: 36, height: 36)
                .background(color, in: Circle())
        }
        .buttonStyle(AwetPress(radius: 18, hoverScale: 1.08))
        .tip(label, t("Klik buat balik ke daftar"))
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        Group {
            if app.isProtected {
                status(.lock, t("Bawaan macOS, nggak bisa dihapus"))
            } else {
                switch uninstall.phase {
                case .scanning:
                    PillButton(t("Lagi nelusurin akar"), width: .infinity, height: 52, isBusy: true) {}
                case .choosing:
                    PillButton(chooseTitle, icon: .trash2, width: .infinity, height: 52) {
                        Task { await uninstall.remove() }
                    }
                    .disabled(!uninstall.canRemove)
                case .removing:
                    PillButton(t("Lagi dicabut"), width: .infinity, height: 52, isBusy: true) {}
                case .settled:
                    settledFooter
                }
            }
        }
        .frame(height: 52)
    }

    private var chooseTitle: String {
        if uninstall.ticked.isEmpty { return t("Centang dulu yang mau dicabut") }
        let tickedApp = uninstall.plan?.leftovers.contains { $0.kind == .app && uninstall.ticked.contains($0.id) } ?? false
        return tickedApp
            ? t("Cabut sampai akar, pindahin ke Tong Sampah")
            : t("App-nya ditinggal, pindahin yang dicentang ke Tong Sampah")
    }

    @ViewBuilder private var settledFooter: some View {
        HStack(spacing: Metrics.gap) {
            if uninstall.outcome != .failed {
                PillButton(
                    t("Balikin"), icon: .undo2, look: uninstall.outcome == .partial ? .card : .primary, width: .infinity,
                    height: 52, isBusy: uninstall.isRestoring
                ) { Task { await uninstall.putBack() } }
                    .help(t("Ambil lagi dari Tong Sampah. Izin yang direset harus dikasih lagi."))
            }
            if uninstall.activeExtensionLeft, let pane = Self.extensionsPane {
                PillButton(t("Buka Setelan Mac"), icon: .externalLink, look: .card, width: .infinity, height: 52) { openURL(pane) }
                    .help(reasonsDetail)
            }
            if uninstall.outcome != .clean {
                PillButton(t("Coba lagi"), icon: .rotateCcw, width: .infinity, height: 52) { Task { await uninstall.retry() } }
                    .disabled(uninstall.isRestoring)
            }
        }
        .overlay(alignment: .top) {
            if uninstall.restoreFailed {
                Text(t("Nggak bisa dibalikin semua. Cek Tong Sampah di Finder."))
                    .font(.note).foregroundStyle(Color.onPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.primaryFill, in: Capsule(style: .circular))
                    .offset(y: -40)
            }
        }
    }

    private func status(_ icon: IconName, _ text: String) -> some View {
        HStack(spacing: 9) {
            Icon(icon, size: 18, color: .ink2)
            Text(text).font(.awet(14)).foregroundStyle(Color.ink2)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color.card, in: Capsule(style: .circular))
        .accessibilityElement(children: .combine)
    }

    // MARK: Failures

    /// Umum > Item Masuk & Ekstensi: only the user can switch another maker's system extension off.
    private static let extensionsPane = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")

    private var reasonsDetail: String {
        uninstall.activeExtensionLeft
            ? t("Ekstensi sistem masih aktif. Matiin di Setelan Sistem > Umum > Item Masuk & Ekstensi.")
            : ""
    }

    private var reasonRows: [(path: URL, note: String)] {
        guard let result = uninstall.result else { return [] }
        let failed = result.failures.map { (path: URL(fileURLWithPath: $0.path), note: $0.reason) }
        let named = Set(failed.map(\.path.path))
        let left = result.remaining.flatMap(\.paths).filter { !named.contains($0.path) }
        return failed + left.map { (path: $0, note: "") }
    }
}
