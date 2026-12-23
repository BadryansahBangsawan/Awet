import AwetCore
import AwetUI
import SwiftUI

/// Content of the Cmd+K card: a field and up to two shelves. The shell draws the card and the scrim.
struct SearchCard: View {
    @State private var model: SearchModel
    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator

    init(query: String = "", defaults: UserDefaults = .standard) {
        _model = State(initialValue: SearchModel(query: query, defaults: defaults))
    }

    private struct Source: Equatable {
        var apps: [AppInfo]
        var groups: [JunkGroup]
        var setups: [WorkSetup]
    }

    var body: some View {
        let source = Source(apps: services.apps.apps.value ?? [], groups: services.cleanup.groups, setups: services.setups.setups)
        VStack(spacing: 12) {
            SearchField(
                text: $model.query, label: t("Cari app, sampah, atau setelan"), size: .large, focusOnAppear: true,
                onSubmit: openSelection, onClose: { navigator.isSearching = false })
            shelves
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .tab], phases: [.down, .repeat], action: move)
        .onChange(of: source, initial: true) { model.update(apps: source.apps, groups: source.groups, setups: source.setups) }
        // On every opening, for the apps that came or went. The list that is there stays meanwhile.
        .task { await services.apps.loadApps() }
        .task(id: model.unmeasured?.id) {
            // Waits until the typing pauses: measuring walks through the app's folders.
            guard let app = model.unmeasured else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await services.apps.measure(app)
        }
    }

    @ViewBuilder private var shelves: some View {
        if model.rows.isEmpty {
            nothing.transition(.opacity)
        } else {
            VStack(spacing: 12) {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 12) {
                        ForEach(row) { target in
                            SearchResultTile(target: target, isSelected: model.selected == target.id) { open(target) }
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .motion(Motion.card, value: model.rows.map { $0.map(\.id) })
        }
    }

    private var isLoading: Bool {
        switch services.apps.apps {
        case .idle, .loading: true
        default: false
        }
    }

    private var nothing: some View {
        var advice = isLoading ? "" : t("Coba kata lain, misalnya nama app")
        if case .failed = services.apps.apps { advice = t("Daftar app nggak kebaca, jadi app belum bisa dicari") }
        return ShelfTile(
            isLoading ? t("Lagi baca daftar app") : t("Nggak ketemu"), word: advice,
            size: CGSize(width: 456, height: 150), objectSize: CGSize(width: 93, height: 93)
        ) {
            if isLoading {
                Spinner(size: 32)
            } else {
                Vessel(.searchCheck, size: 93, level: 0)
            }
        }
    }

    // MARK: Keys

    private func move(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        switch press.key {
        case .upArrow: model.stepRow(-1)
        case .downArrow: model.stepRow(1)
        case .leftArrow where press.modifiers.contains(.shift), .rightArrow where press.modifiers.contains(.shift): return .ignored
        case .leftArrow: model.step(-1)
        case .rightArrow: model.step(1)
        default: model.step(press.modifiers.contains(.shift) ? -1 : 1)
        }
        return .handled
    }

    private func openSelection() {
        if let target = model.selection { open(target) }
    }

    private func open(_ target: SearchTarget) {
        model.open(target, with: navigator, apps: services.apps)
    }
}

/// An object on its shelf. The shelf of the selected one is ink.
private struct SearchResultTile: View {
    let target: SearchTarget
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        ShelfTile(
            target.title, word: target.word, size: CGSize(width: 144, height: 150), objectSize: objectSize,
            hint: target.hint, action: action
        ) { object }
        .overlay(alignment: .top) {
            Shelf(color: .ink)
                .scaleEffect(x: isSelected ? 1 : 0)
                .opacity(isSelected ? 1 : 0)
                .offset(y: 98)
                .allowsHitTesting(false)
                .motion(Motion.slide, value: isSelected)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var objectSize: CGSize {
        if case .app = target.look { CGSize(width: 92, height: 92) } else { CGSize(width: 93, height: 93) }
    }

    @ViewBuilder private var object: some View {
        switch target.look {
        case .app(let app): Jar(bundleID: app.bundleID, url: app.url, size: 92, level: 60)
        case .vessel(let kind, let level, let color): Vessel(kind, size: 93, level: level, color: color)
        case .solid(let kind): Vessel(solid: kind, size: 93, detail: .card)
        }
    }
}
