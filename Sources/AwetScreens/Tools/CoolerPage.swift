import AwetCore
import AwetUI
import SwiftUI

/// Pendingin: the Mac on its cooler, how hot it is, the mode, what the cooler does, and the last hour.
/// Aturan and Tempat open over it, and work also without a cooler.
struct CoolerPage: View {
    static let rulesRequest = "cooler.rules"
    static let placesRequest = "cooler.places"

    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @Environment(Navigator.self) private var navigator: Navigator
    /// Which page is open and the draft; shared by every visit.
    @State private var model: CoolerPageModel
    /// The readers and the fan are this view's own: a view that is leaving must not stop the next one's.
    @State private var readers = CoolerPageModel()
    @State private var isOnScreen = false
    @State private var choosesPlace: Bool

    /// `choosesPlace` opens the place menu from the start, for a picture of it.
    @MainActor init(model: CoolerPageModel? = nil, choosesPlace: Bool = false) {
        _model = State(initialValue: model ?? CoolerPageModel())
        _choosesPlace = State(initialValue: choosesPlace)
    }

    var body: some View {
        let cooler = services.cooler
        let screen = CoolerFacts.screen(link: cooler.link, isKnown: cooler.isKnown, mode: cooler.mode)
        let turns = model.place == .home && CoolerFacts.turns(link: cooler.link, reading: cooler.reading, isStill: isStill)
        Group {
            switch model.place {
            case .rules: sub(t("Aturan")) { CoolerRulesPage(model: model) }
            case .places: sub(t("Tempat")) { CoolerPlacesPage(model: model) }
            case .home:
                if screen == .page {
                    page
                } else {
                    CoolerAbsent(screen: screen, size: roomSize)
                }
            }
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .modalCard(isPresented: $model.asksDiscard, width: 320) { discardQuestion }
        .modalCard(isPresented: placeShown, width: 260, padding: 10) {
            if let wifi = model.openPlace { CoolerPlaceCard(cooler: cooler, wifi: wifi) { [model] in model.openPlace = nil } }
        }
        .onAppear {
            isOnScreen = true
            readers.start(cooler, services.system)
            takeRequest()
        }
        .onDisappear {
            isOnScreen = false
            readers.stop()
            readers.motion.run(false)
            model.leave(cooler)
        }
        .onWindowVisibility { visible in
            if visible && isOnScreen { readers.start(cooler, services.system) } else { readers.stop() }
        }
        .onChange(of: navigator.request) { takeRequest() }
        .onChange(of: turns, initial: true) { readers.motion.run(turns) }
    }

    private var placeShown: Binding<Bool> {
        Binding(get: { model.openPlace != nil }, set: { if !$0 { model.openPlace = nil } })
    }

    /// Search opens a page below this one.
    private func takeRequest() {
        guard let request = navigator.request, request.hasPrefix("cooler.") else { return }
        navigator.request = nil
        choosesPlace = false
        if request == Self.rulesRequest { model.open(.rules) }
        if request == Self.placesRequest { model.open(.places) }
    }

    private func sub<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        content()
            .roomHeader { SSDHeader(title: title, back: { [model, services] in model.back(services.cooler) }) { EmptyView() } }
            .background {
                // Escape goes back, unless a card over the page takes it.
                if !model.asksDiscard && model.openPlace == nil {
                    Button("") { model.back(services.cooler) }
                        .keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                }
            }
    }

    private var discardQuestion: some View {
        VStack(spacing: 16) {
            Text(t("Buang aturan yang belum dipakai?")).font(.awet(17)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 44) { [model] in model.asksDiscard = false }
                PillButton(t("Buang"), icon: .trash2, width: .infinity, height: 44) { [model] in model.discard() }
            }
        }
    }

    private var page: some View {
        let cooler = services.cooler
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                CoolerHero(size: CGSize(width: roomSize.width, height: roomSize.height - 274))
                HStack(spacing: 0) {
                    CoolerModes()
                    RoundButton(.slidersHorizontal, label: t("Aturan pendingin"), size: 40) { model.open(.rules) }
                        .padding(.leading, 8)
                    Spacer(minLength: 12)
                    CoolerPlaceButton(isOpen: $choosesPlace)
                }
                .padding(.top, 10)
                CoolerObjects(width: roomSize.width, motion: readers.motion)
                    .padding(.top, 18)
                CoolerChart(width: roomSize.width, history: cooler.history, lowest: cooler.air.lowestPlateC)
                    .padding(.top, 16)
            }
            if choosesPlace {
                Color.clear.contentShape(Rectangle()).onTapGesture { choosesPlace = false }.accessibilityHidden(true)
                CoolerPlaceMenu(isOpen: $choosesPlace) {
                    choosesPlace = false
                    model.open(.places)
                }
                .frame(width: roomSize.width, alignment: .trailing)
                .offset(y: roomSize.height - 274 + 56)
            }
        }
    }
}
