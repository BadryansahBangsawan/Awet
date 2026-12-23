import AwetCore
import AwetUI
import SwiftUI

/// "Terpasang": the list and the tank of the chosen app, or the uninstall screen of one of them.
struct InstalledPage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        InstalledContent(model: AppsModel.of(services.apps))
    }
}

private struct InstalledContent: View {
    @Bindable var model: AppsModel
    @Environment(Navigator.self) private var navigator: Navigator
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        Group {
            if let uninstall = model.uninstall {
                UninstallPage(model: model, uninstall: uninstall).id(ObjectIdentifier(uninstall))
            } else {
                list
            }
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .appsPage(model)
        .task {
            await model.load()
            takeSelection()
        }
        // An app may have come or gone in Finder meanwhile.
        .onLookAgain { _ in await model.load() }
        .onChange(of: navigator.request) { takeSelection() }
    }

    @ViewBuilder private var list: some View {
        switch model.service.apps {
        case .idle, .loading:
            AppsWaiting(title: t("Lagi ngitung app kamu"))
        case .failed(let reason):
            StateMessage.failed(reason) { Task { await model.load() } }
        case .ready(let apps):
            if apps.isEmpty {
                StateMessage(
                    .appWindow, level: 0, title: t("Belum ada app yang ketemu"), button: t("Cari lagi"), icon: .rotateCcw
                ) { Task { await model.load() } }
            } else {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    AppList(model: model)
                        .frame(width: 232, height: roomSize.height)
                    if let app = model.selected {
                        AppDetail(model: model, app: app, size: CGSize(width: roomSize.width - 244, height: roomSize.height))
                    } else {
                        StateMessage(.searchCheck, level: 0, title: t("Nggak ada yang cocok"))
                    }
                }
            }
        }
    }

    private func takeSelection() {
        guard let request = navigator.request, !model.all.isEmpty else { return }
        model.select(bundleID: request)
        navigator.request = nil
    }
}
