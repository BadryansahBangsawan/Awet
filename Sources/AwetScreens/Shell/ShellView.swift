import AwetCore
import AwetUI
import SwiftUI

/// The main window: rail, header row, open page, search card, first run.
public struct ShellView: View {
    private let services: AppServices
    private let registry: RoomRegistry
    private let isSnapshot: Bool
    private let reduceMotion: Bool?
    @State private var navigator: Navigator

    @MainActor
    public init(
        services: AppServices, registry: RoomRegistry? = nil, navigator: Navigator? = nil, isSnapshot: Bool = false,
        reduceMotion: Bool? = nil
    ) {
        self.services = services
        self.registry = registry ?? .standard
        self.isSnapshot = isSnapshot
        self.reduceMotion = reduceMotion
        _navigator = State(initialValue: navigator ?? Navigator())
    }

    public var body: some View {
        AwetRoot(reduceMotion: reduceMotion) {
            // The choice stays outside the geometry reader, whose content is made during layout: there the animation of a
            // change can get lost, and the first run would vanish instead of draining.
            ZStack {
                if let welcome = registry.welcome, !isSnapshot, !services.preferences.onboardingDone {
                    FirstRun(content: welcome())
                } else {
                    GeometryReader { window($0.size) }
                }
            }
            .background(Color.canvas)
        }
        .environment(navigator)
        .services(services)
        .ignoresSafeArea()
    }

    private func window(_ size: CGSize) -> some View {
        let room = CGSize(width: size.width - 124, height: size.height - 76)
        return ZStack(alignment: .topLeading) {
            RoomView(registry: registry)
                .environment(\.roomSize, room)
                .frame(width: room.width, height: size.height - 28, alignment: .topLeading)
                .offset(x: Metrics.roomX, y: 14)
            Rail(height: size.height - 16, drawsLights: isSnapshot)
                .offset(x: 8, y: 8)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .modalCard(isPresented: $navigator.isSearching, width: 480, padding: 12, radius: Metrics.modalRadius, top: 96) {
            if let search = registry.searchCard { search().environment(navigator).services(services) }
        }
    }
}

/// The first run over the whole window, and the way it leaves.
private struct FirstRun: View {
    let content: AnyView
    @Environment(\.isStill) private var isStill: Bool
    var body: some View {
        content
            .transition(isStill ? .identity : .welcomeDrain)
            .zIndex(1)
    }
}

/// Header row and the open page.
private struct RoomView: View {
    let registry: RoomRegistry
    @Environment(Navigator.self) private var navigator: Navigator
    @Environment(\.isStill) private var isStill: Bool
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let pages: [RoomPage] = registry.pages[navigator.room] ?? []
        let page: RoomPage? = pages.first { $0.id == navigator.page[navigator.room] } ?? pages.first
        ZStack(alignment: .topLeading) {
            if let page {
                page.content()
                    .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
                    .id("\(navigator.room.rawValue).\(page.id)")
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity.animation(.linear(duration: 0.08))))
            }
        }
        .animation(isStill ? nil : Motion.card, value: "\(navigator.room.rawValue).\(page?.id ?? "")")
        .padding(.top, 48)
        .overlayPreferenceValue(RoomHeaderKey.self, alignment: .topLeading) { custom in
            header(pages: pages, page: page, custom: custom)
        }
    }

    private func header(pages: [RoomPage], page: RoomPage?, custom: RoomHeaderKey.Box?) -> some View {
        HStack(spacing: Metrics.gap) {
            if let custom {
                custom.view
            } else if pages.count > 1 {
                IconTabs(
                    pages.map { TabItem($0.id, $0.title, $0.icon ?? .square) },
                    selection: Binding(get: { page?.id ?? "" }, set: { navigator.open(navigator.room, page: $0) }))
            }
            Spacer(minLength: 0)
            RoundButton(.search, label: t("Cari"), detail: "⌘K") { navigator.isSearching = true }
        }
        .frame(height: 36)
    }
}
