import AwetCore
import AwetUI
import SwiftUI

/// Said where an app is chosen or looked at.
private var soundWarning: String { t("App yang lagi muter suara bisa putus-putus kalau diperlambat.") }

/// One listed app: what happens to it now, its switch and the way out of the list.
struct SaverAppCard: View {
    static let width: CGFloat = 300
    let bundleID: String
    let isCharging: Bool
    let close: () -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        if let app = services.saver.apps.first(where: { $0.bundleID == bundleID }) {
            VStack(spacing: 10) {
                AppIcon(bundleID: app.bundleID, url: app.url, size: 56)
                Text(app.name).font(.cardTitle).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
                Text(app.status(isCharging: isCharging)).font(.body13).foregroundStyle(Color.ink2)
                TubeSwitch(isOn: app.isOn, label: t("Perlambat %@", app.name)) { services.saver.set(app.bundleID, on: $0) }
                Text(soundWarning).font(.note).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    PillButton(t("Keluarkan"), icon: .trash2, look: .inset, width: .infinity, height: 40) {
                        services.saver.remove(app.bundleID)
                        close()
                    }
                    PillButton(t("Tutup"), look: .primary, width: .infinity, height: 40, action: close)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Picks an app to put on the list, running ones first.
struct SaverPickerCard: View {
    static let width: CGFloat = 340
    let close: () -> Void
    @Environment(\.services) private var services: AppServices
    @State private var choices: [SaverChoice]?
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Tambah app")).font(.cardTitle).foregroundStyle(Color.ink)
            SearchField(text: $query, label: t("Cari app"), focusOnAppear: true, onSubmit: { shown.first.map(pick) })
            list.frame(height: 250)
            Text(soundWarning).font(.note).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .task { choices = await services.saver.choices() }
    }

    private var shown: [SaverChoice] {
        let all = choices ?? []
        return query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private var list: some View {
        if choices == nil {
            Spinner(size: 24).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.isEmpty {
            Text(t("Nggak ada app yang cocok")).font(.body13).foregroundStyle(Color.ink2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(shown) { choice in row(choice) }
                }
            }
        }
    }

    private func row(_ choice: SaverChoice) -> some View {
        Button { pick(choice) } label: {
            HStack(spacing: 10) {
                AppIcon(bundleID: choice.bundleID, url: choice.url, size: 24)
                Text(choice.name).font(.body13).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if choice.isRunning {
                    Text(t("Lagi dibuka")).font(.note).foregroundStyle(Color.ink2)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(AwetPress(radius: 10, hoverScale: 1))
    }

    private func pick(_ choice: SaverChoice) {
        services.saver.add(choice)
        close()
    }
}
