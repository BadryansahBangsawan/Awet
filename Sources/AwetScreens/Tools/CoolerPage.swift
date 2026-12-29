import AwetCore
import AwetUI
import SwiftUI

/// Pendingin: the Mac on its cooler, how hot it is, the mode, what the cooler does, and the last hour.
struct CoolerPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @State private var model = CoolerPageModel()
    @State private var isOnScreen = false
    @State private var choosesPlace: Bool

    /// `choosesPlace` opens the place menu from the start, for a picture of it.
    init(choosesPlace: Bool = false) { _choosesPlace = State(initialValue: choosesPlace) }

    var body: some View {
        let cooler = services.cooler
        let screen = CoolerFacts.screen(link: cooler.link, isKnown: cooler.isKnown, mode: cooler.mode)
        let turns = CoolerFacts.turns(link: cooler.link, reading: cooler.reading, isStill: isStill)
        Group {
            if screen == .page {
                page
            } else {
                CoolerAbsent(screen: screen, size: roomSize)
            }
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .onAppear {
            isOnScreen = true
            model.start(cooler, services.system)
        }
        .onDisappear {
            isOnScreen = false
            model.stop()
            model.motion.run(false)
        }
        .onWindowVisibility { visible in
            if visible && isOnScreen { model.start(cooler, services.system) } else { model.stop() }
        }
        .onChange(of: turns, initial: true) { model.motion.run(turns) }
    }

    private var page: some View {
        let cooler = services.cooler
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                CoolerHero(size: CGSize(width: roomSize.width, height: roomSize.height - 274))
                HStack(spacing: 0) {
                    CoolerModes()
                    Spacer(minLength: 12)
                    CoolerPlaceButton(isOpen: $choosesPlace)
                }
                .padding(.top, 10)
                CoolerObjects(width: roomSize.width, motion: model.motion)
                    .padding(.top, 18)
                CoolerChart(width: roomSize.width, history: cooler.history, lowest: cooler.air.lowestPlateC)
                    .padding(.top, 16)
            }
            if choosesPlace {
                Color.clear.contentShape(Rectangle()).onTapGesture { choosesPlace = false }.accessibilityHidden(true)
                CoolerPlaceMenu(isOpen: $choosesPlace)
                    .frame(width: roomSize.width, alignment: .trailing)
                    .offset(y: roomSize.height - 274 + 56)
            }
        }
    }
}
