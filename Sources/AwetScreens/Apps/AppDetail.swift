import AwetCore
import AwetUI
import SwiftUI

/// The right side: tank of the chosen app, its parts, and the way to remove it.
struct AppDetail: View {
    let model: AppsModel
    let app: AppInfo
    let size: CGSize

    @State private var pouring = false
    @State private var shownID: String?
    @State private var asksCache = false
    @Environment(\.services) private var services: AppServices

    var body: some View {
        VStack(spacing: 13) {
            tank.frame(width: size.width, height: size.height - 206)
            tiles
            removeButton
        }
        .frame(width: size.width, alignment: .top)
        .task(id: app.id) {
            // The level of a newly chosen app pours in; opening the page does not count as choosing.
            let before = shownID
            shownID = app.id
            pouring = false
            guard before != nil, before != app.id else { return }
            try? await Task.sleep(for: .milliseconds(30))
            pouring = true
            try? await Task.sleep(for: .milliseconds(1100))
            pouring = false
        }
        .modalCard(isPresented: $asksCache, width: 320) {
            AppsQuestion(
                title: t("Kuras cache %@?", app.name),
                detail: cacheQuestion, button: t("Kuras"), icon: .brushCleaning,
                confirm: {
                    asksCache = false
                    Task { await model.clearCache(of: app) }
                },
                cancel: { asksCache = false })
        }
    }

    private var cacheQuestion: String {
        let base = t("%@ dihapus permanen. App bikin lagi sendiri pas dipakai.", AppsText.bytes(app.cacheBytes ?? 0))
        return model.isRunning(app.bundleID) ? base + " " + t("Tutup %@ dulu biar bersih.", app.name) : base
    }

    // MARK: Tank

    private var tank: some View {
        let total = app.totalBytes
        let largest = Double(model.largestBytes)
        // 80 at most: above that the number would run into the name.
        let level = total.map { min(80, max(22, Double($0) / largest * 100)) } ?? 0
        let cache = model.clearedCache.contains(app.id) ? 0 : min(level, Double(app.cacheBytes ?? 0) / largest * 100)
        let number = total.map(AppsText.size)
        let opened = AppsText.lastOpened(app.lastOpened, now: model.now())
        return CaughtUpTank(inputs: [level, cache, pouring ? 1 : 0]) { step in
            Tank(
                level: level, label: app.name,
                spoken: [total.map(AppsText.bytes) ?? t("Lagi diukur"), t("Terakhir dibuka: %@", opened)].joined(separator: ", "),
                number: TankNumber(number?.value ?? "…", unit: number?.unit ?? "", size: 84),
                status: [TankStatus(.clock, opened)],
                layers: [TankLayer(id: "cache", percent: cache, color: .sand2), step], flows: pouring)
                .overlay(alignment: .top) {
                    HStack(spacing: 10) {
                        AppIcon(bundleID: app.bundleID, url: app.url, size: 28)
                        Text(app.name).font(.awet(15)).foregroundStyle(Color.onTank).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
        }
    }

    // MARK: Parts of the app

    private var tiles: some View {
        let width = ((size.width - 3 * Metrics.gap) / 4).rounded(.down)
        let total = app.totalBytes ?? 0
        let cleared = model.clearedCache.contains(app.id)
        let cache = cleared ? 0 : app.cacheBytes
        return HStack(spacing: Metrics.gap) {
            ShelfTile(
                text(app.cacheBytes), word: cleared ? t("Cache dikuras") : t("Cache"), size: tileSize(width),
                objectSize: CGSize(width: 60, height: 60),
                label: cleared ? t("Cache udah dikuras") : t("Kuras cache %@", text(app.cacheBytes)),
                hint: t("Dihapus permanen, dibuat ulang sendiri sama app"),
                action: (cache ?? 0) > 0 ? { asksCache = true } : nil
            ) {
                Vessel(.fileStack, size: 60, level: AppsText.level(cache, of: total), color: .sand2)
            } corner: {
                if model.busyCache.contains(app.id) {
                    Spinner(size: 16)
                } else if (cache ?? 0) > 0 {
                    Icon(.brushCleaning, size: 16, color: .ink)
                }
            }
            ShelfTile(
                text(app.appBytes), word: t("App"), size: tileSize(width), objectSize: CGSize(width: 60, height: 60),
                label: t("App %@, lihat di Finder", text(app.appBytes)),
                action: { services.spaceMap.reveal(app.url) }
            ) {
                Vessel(.appWindow, size: 60, level: AppsText.level(app.appBytes, of: total))
            }
            ShelfTile(
                text(app.dataBytes), word: t("Data"), size: tileSize(width), objectSize: CGSize(width: 60, height: 60),
                label: t("Data %@", text(app.dataBytes)), hint: t("Login, chat dan file yang disimpan app")
            ) {
                Vessel(.keyRound, size: 60, level: AppsText.level(app.dataBytes, of: total))
            }
            loginTile(width)
        }
        .frame(height: 134)
    }

    private func loginTile(_ width: CGFloat) -> some View {
        let on = model.opensAtLogin(app)
        let known = app.opensAtLogin != nil && !app.isProtected
        return ShelfTile(
            "", word: t("Otomatis"), size: tileSize(width), objectSize: CGSize(width: 60, height: 60), cornerAt: .tube,
            label: on ? t("Kebuka sendiri pas login") : t("Nggak kebuka sendiri"),
            hint: known ? "" : t("Belum bisa diatur dari sini")
        ) {
            Vessel(.power, size: 60, level: on ? 88 : 0)
        } corner: {
            TubeSwitch(isOn: on, label: t("Buka otomatis pas login")) { new in
                Task { await model.setOpensAtLogin(new, app: app) }
            }
            .disabled(!known || model.busyLogin.contains(app.id))
            .opacity(known ? 1 : 0.45)
        }
    }

    private func tileSize(_ width: CGFloat) -> CGSize { CGSize(width: width, height: 134) }
    private func text(_ bytes: Int64?) -> String { bytes.map(AppsText.bytes) ?? "…" }

    @ViewBuilder private var removeButton: some View {
        if app.isProtected {
            HStack(spacing: 9) {
                Icon(.lock, size: 18, color: .ink2)
                Text(t("Bawaan macOS, nggak bisa dihapus")).font(.awet(14)).foregroundStyle(Color.ink2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Color.card, in: Capsule(style: .circular))
            .accessibilityElement(children: .combine)
        } else {
            PillButton(t("Hapus %@", AppsText.short(app.name)), icon: .trash2, width: .infinity) { model.openUninstall(app) }
                .help(t("Lihat dulu apa aja yang dicabut"))
        }
    }
}
