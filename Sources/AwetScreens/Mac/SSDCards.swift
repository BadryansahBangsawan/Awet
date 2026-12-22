import AwetCore
import AwetUI
import SwiftUI

/// One app: what it wrote today, close it or leave it alone.
struct SSDAppCard: View {
    let app: AppWrite
    let model: SSDModel
    let storage: any StorageService

    var body: some View {
        let over = storage.disks.first(where: \.isInternal)?.isOverBudget == true
        VStack(spacing: 14) {
            SSDWriterObject(app: app, size: 150, level: 82, hot: over)
            VStack(spacing: 4) {
                Text(SSDFacts.text(app.bytes)).font(.awet(44)).kerning(-1.5).foregroundStyle(Color.ink)
                Text(t("Ditulis %@ hari ini", app.name)).font(.note).foregroundStyle(Color.ink2)
                    .lineLimit(2).multilineTextAlignment(.center)
                if !app.canQuit {
                    Text(t("App ini lagi nggak bisa ditutup dari sini")).font(.note).foregroundStyle(Color.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                PillButton(app.isIgnored ? t("Pantau lagi") : t("Biarkan"), look: .inset, width: app.canQuit ? 122 : .infinity, height: 48) {
                    model.ignore(app, !app.isIgnored, storage)
                }
                .tip(app.isIgnored ? t("Pantau lagi") : t("Biarkan app ini"), t("Nggak dikasih tahu lagi kalau app ini banyak nulis"))
                if app.canQuit {
                    PillButton(t("Tutup %@", app.name), icon: .x, width: .infinity, height: 48) {
                        Task { await model.quit(app, storage) }
                    }
                }
            }
        }
    }
}

/// The apps the user chose to leave alone, each with a way back.
struct SSDIgnoredCard: View {
    let model: SSDModel
    let storage: any StorageService

    var body: some View {
        VStack(spacing: 12) {
            Text(t("App yang dibiarin")).font(.cardTitle).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(storage.ignoredApps) { app in
                        HStack(spacing: 10) {
                            Text(app.name).font(.body13).foregroundStyle(Color.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            PillButton(t("Pantau lagi"), look: .inset, height: 30) { model.ignore(app, false, storage) }
                                .accessibilityLabel(t("Pantau lagi %@", app.name))
                        }
                    }
                }
            }
            .frame(height: min(220, CGFloat(storage.ignoredApps.count) * 38))
            PillButton(t("Selesai"), icon: .check, width: .infinity, height: 44) { model.showsIgnored = false }
        }
    }
}
