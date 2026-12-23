import AwetCore
import AwetUI
import SwiftUI

/// New versions as jars that fill while they download.
struct UpdatesPage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let model = AppsModel.of(services.apps)
        UpdatesContent(model: model, updates: model.updates)
    }
}

private struct UpdatesContent: View {
    let model: AppsModel
    let updates: UpdatesModel
    @Environment(\.roomSize) private var roomSize: CGSize

    private enum Cell: Identifiable {
        case update(AppUpdate, Int), current(Int), store, all
        var id: String {
            switch self {
            case .update(let update, _): update.id
            case .current: "current"
            case .store: "store"
            case .all: "all"
            }
        }
    }

    var body: some View {
        content
            .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
            .appsPage(model)
            .task { await updates.check() }
            .onLookAgain { _ in await updates.check() }
    }

    @ViewBuilder private var content: some View {
        switch model.service.updates {
        case .idle, .loading:
            AppsWaiting(title: t("Lagi nyari versi baru"))
        case .failed(let reason):
            StateMessage.failed(reason) { Task { await updates.check(again: true) } }
        case .ready(let found):
            if found.isEmpty {
                StateMessage(
                    .checkCheck, level: 88, title: t("Semua udah terbaru"),
                    detail: t("App dari App Store di-update lewat App Store"), button: t("Buka App Store"),
                    icon: .arrowUpRight
                ) { updates.openAppStore() }
            } else {
                grid(found)
            }
        }
    }

    /// Three columns as drawn; more only when there is a lot to show and room for it.
    private var columns: Int {
        updates.all.count <= 3 ? 3 : max(3, Int((roomSize.width + 12) / 232))
    }

    private var tileHeight: CGFloat {
        updates.all.count <= 3 ? max(256, ((roomSize.height - 12) / 2).rounded(.down)) : 256
    }

    private func cells(_ found: [AppUpdate]) -> [Cell] {
        let apps = found.enumerated().map { Cell.update($1, $0) }
        let current = updates.upToDateCount.map { [Cell.current($0)] } ?? []
        // With more than one row of updates the button would scroll away, so it moves to the front.
        return found.count > columns ? [.all] + apps + current + [.store] : apps + current + [.store, .all]
    }

    private func grid(_ found: [AppUpdate]) -> some View {
        let width = ((roomSize.width - CGFloat(columns - 1) * 12) / CGFloat(columns)).rounded(.down)
        let size = CGSize(width: width, height: tileHeight)
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 12), count: columns), spacing: 12) {
                ForEach(cells(found)) { cell in
                    switch cell {
                    case .update(let update, let index): UpdateTile(updates: updates, update: update, index: index, size: size)
                    case .current(let count): currentTile(count, size: size)
                    case .store: storeTile(size)
                    case .all: allTile(size)
                    }
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func currentTile(_ count: Int, size: CGSize) -> some View {
        ShelfTile(
            Fmt.number(Double(count)), word: t("Udah terbaru"), size: size, objectSize: CGSize(width: 126, height: 126),
            label: t("%ld app udah terbaru", count)
        ) {
            Vessel(.checkCheck, size: 126, level: 88)
        }
    }

    private func storeTile(_ size: CGSize) -> some View {
        ShelfTile(
            t("App Store"), size: size, objectSize: CGSize(width: 126, height: 126), label: t("Buka App Store"),
            hint: t("App dari App Store di-update di sana"), action: { updates.openAppStore() }
        ) {
            Vessel(solid: .store, size: 126)
        } corner: {
            Icon(.arrowUpRight, size: 17, color: .ink2)
        }
    }

    private func allTile(_ size: CGSize) -> some View {
        let count = updates.chosen.count
        let title = updates.isBusy ? t("Lagi update") : count == 0 ? t("Pilih dulu") : t("Update %ld", count)
        return HeroTile(title, icon: .download, size: size, isBusy: updates.isBusy) {
            Task { await updates.updateChosen() }
        }
        .disabled(count == 0 && !updates.isBusy)
    }
}

private struct UpdateTile: View {
    let updates: UpdatesModel
    let update: AppUpdate
    let index: Int
    let size: CGSize

    /// Resting levels from the design, so a row of jars does not look stamped.
    private static let rest: [Double] = [44, 58, 70]

    var body: some View {
        let app = update.app
        ShelfTile(
            app.name, word: word, titleColor: failure == nil ? .ink : .floatText, size: size,
            objectSize: CGSize(width: 130, height: 130), label: "\(app.name), \(word)", hint: hint, action: action
        ) {
            Jar(bundleID: app.bundleID, url: app.url, size: 130, level: level, color: failure == nil ? .water : .float)
        } corner: {
            corner
        } footer: {
            if failure != nil {
                PillButton(t("Coba lagi"), icon: .rotateCcw, look: .card, height: 32) {
                    Task { await updates.retry(update) }
                }
                .disabled(updates.isBusy)
            }
        }
    }

    private var failure: String? { if case .failed(let reason) = update.state { reason } else { nil } }

    private var level: Double {
        switch update.state {
        case .available: Self.rest[index % Self.rest.count]
        case .downloading(let done): 4 + 96 * min(1, max(0, done))
        case .installing, .done: 100
        case .failed: 22
        }
    }

    private var word: String {
        switch update.state {
        case .available: "\(update.app.version)  \u{2192}  \(update.newVersion)"
        case .downloading(let done): t("Ngunduh %ld%%", Int((min(1, max(0, done)) * 100).rounded()))
        case .installing: t("Lagi dipasang")
        case .done: t("Udah %@", update.newVersion)
        case .failed: t("Gagal di-update")
        }
    }

    private var hint: String {
        if let failure { return failure }
        if update.fromAppStore { return t("Dari App Store, update-nya di sana") }
        return switch update.state {
        case .available: updates.isTicked(update) ? t("Ikut di-update") : t("Dilewat")
        default: ""
        }
    }

    private var action: (() -> Void)? {
        if update.fromAppStore { return { updates.openAppStore() } }
        return switch update.state {
        case .available: { updates.toggle(update) }
        case .failed: { updates.toggle(update) }
        case .downloading, .installing, .done: nil
        }
    }

    @ViewBuilder private var corner: some View {
        if update.fromAppStore {
            Icon(.store, size: 17, color: .ink2)
        } else {
            switch update.state {
            case .available, .failed: TickMark(isOn: updates.isTicked(update))
            case .downloading, .installing: Spinner(size: 17)
            case .done: Icon(.check, size: 18, color: .waterText)
            }
        }
    }
}
