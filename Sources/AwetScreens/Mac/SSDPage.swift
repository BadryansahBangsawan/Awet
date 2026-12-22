import AwetCore
import AwetUI
import SwiftUI

/// SSD: how long the disk lasts, what wears it, and unplugging the external one.
struct SSDPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var model = SSDModel()
    @State private var isOnScreen = false

    private var storage: any StorageService { services.storage }

    var body: some View {
        content
            .notice($model.notice)
            .modalCard(isPresented: appShown, width: 400, padding: 20, radius: 26) {
                if let app = openedApp { SSDAppCard(app: app, model: model, storage: storage) }
            }
            .modalCard(isPresented: $model.showsIgnored, width: 360) { SSDIgnoredCard(model: model, storage: storage) }
            .onAppear {
                isOnScreen = true
                model.start(storage)
                takeRequest()
            }
            .onDisappear {
                isOnScreen = false
                model.stop()
            }
            .onWindowVisibility { visible in
                if visible && isOnScreen { model.start(storage) } else { model.stop() }
            }
            .onChange(of: navigator.request) { takeRequest() }
    }

    private var openedApp: AppWrite? { storage.appsToday.first { $0.id == model.openApp } }

    private var appShown: Binding<Bool> {
        Binding(get: { openedApp != nil }, set: { if !$0 { model.openApp = nil } })
    }

    /// `ssd.history`, `ssd.external` and `ssd.app.<id>` from search or elsewhere.
    private func takeRequest() {
        guard let request = navigator.request, request.hasPrefix("ssd.") else { return }
        navigator.request = nil
        if request == "ssd.history" { model.showHistory() }
        if request == "ssd.external" { model.showExternal(storage) }
        if request.hasPrefix("ssd.app.") { model.openApp = String(request.dropFirst("ssd.app.".count)) }
        if request == "ssd.ignored" { model.showsIgnored = true }
    }

    @ViewBuilder private var content: some View {
        if !storage.isOn {
            StateMessage(
                .hardDrive, level: 0, title: t("Jaga SSD lagi mati"),
                detail: t("Kesehatan SSD dan tulisannya nggak dibaca sama sekali."), button: t("Nyalain"), icon: .power
            ) { storage.setOn(true) }
        } else if !storage.hasRead {
            VStack(spacing: 12) {
                Spinner(size: 28)
                Text(t("Lagi baca SSD kamu")).font(.note).foregroundStyle(Color.ink2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch model.place {
            case .home: SSDHome(model: model, storage: storage)
            case .history: SSDHistoryView(model: model, storage: storage)
            case .external: SSDExternalView(model: model, storage: storage)
            }
        }
    }
}

/// Back button and title, in place of the tabs.
struct SSDHeader<Extra: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(spacing: 12) {
            RoundButton(.chevronLeft, label: t("Kembali"), action: back)
            Text(title).font(.cardTitle).foregroundStyle(Color.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            extra
        }
    }
}
