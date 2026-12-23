import AwetCore
import AwetUI
import SwiftUI

extension BatteryStatus {
    /// The charger feeds the Mac, so the listed apps run normally. Draining to the limit runs on the battery with the charger
    /// plugged in.
    var runsOnCharger: Bool {
        switch phase {
        case .batteryOnly, .drainingToLimit: false
        default: reading.adapterConnected
        }
    }
}

extension SaverApp {
    /// The water in the jar: its share of the processor, full at a fifth of all cores. Empty when not running.
    var jarLevel: Double { isRunning ? min(88, 12 + cpu * 400) : 0 }

    func status(isCharging: Bool) -> String {
        if !isRunning { return t("Lagi nggak dibuka") }
        if !isOn { return t("Jalan normal") }
        return isCharging ? t("Lagi dicas, jadi jalan normal") : t("Pelan, kecuali pas di depan")
    }
}

/// The apps to slow down on battery: a jar and a switch each, then the plus.
struct SaverShelf: View {
    let saver: any SaverService
    let isCharging: Bool
    let width: CGFloat
    let open: (SaverApp) -> Void
    let add: () -> Void

    static let tile = CGSize(width: 127, height: 226)

    var body: some View {
        let apps = saver.apps
        let room = width - Self.tile.width - Metrics.gap
        let needed = CGFloat(apps.count) * (Self.tile.width + Metrics.gap) - Metrics.gap
        HStack(alignment: .top, spacing: Metrics.gap) {
            if needed > room {
                ScrollView(.horizontal) { row(apps) }
                    .frame(width: room, height: Self.tile.height)
            } else if !apps.isEmpty {
                row(apps)
            }
            plus
            if apps.isEmpty {
                Text(t("Pilih app yang boleh pelan pas pakai baterai"))
                    .font(.body13)
                    .foregroundStyle(Color.ink2)
                    .frame(width: 200, alignment: .leading)
                    .padding(.top, 90)
            }
        }
        .frame(width: width, height: Self.tile.height, alignment: .topLeading)
        .overlay(alignment: .top) {
            if let note {
                Text(note).font(.note).foregroundStyle(Color.ink2).lineLimit(1).padding(.top, 18)
            }
        }
    }

    private var note: String? {
        if let error = saver.lastError { return error }
        return isCharging && saver.apps.contains(where: \.isOn) ? t("Lagi dicas, jadi semua app jalan normal") : nil
    }

    private func row(_ apps: [SaverApp]) -> some View {
        HStack(spacing: Metrics.gap) {
            ForEach(apps) { app in
                tile(app)
            }
        }
    }

    private func tile(_ app: SaverApp) -> some View {
        ShelfTile(
            "", size: Self.tile, objectSize: CGSize(width: 84, height: 84), cornerAt: .tube,
            label: "\(app.name), \(app.status(isCharging: isCharging))", hint: t("Buat ngeluarin dari daftar, klik"),
            action: { open(app) }
        ) {
            Jar(bundleID: app.bundleID, url: app.url, size: 84, level: app.jarLevel)
                .opacity(app.isRunning ? 1 : 0.5)
        } corner: {
            TubeSwitch(isOn: app.isOn, label: t("Perlambat %@", app.name)) { saver.set(app.bundleID, on: $0) }
        }
        .contextMenu {
            Button(t("Keluarkan dari daftar")) { saver.remove(app.bundleID) }
        }
    }

    private var plus: some View {
        ShelfTile(
            "", size: Self.tile, objectSize: CGSize(width: 93, height: 93), label: t("Tambah app"), action: add
        ) {
            Vessel(solid: .plus, size: 93)
        }
    }
}
