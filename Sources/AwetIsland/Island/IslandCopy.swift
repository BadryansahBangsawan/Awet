import AppKit
import AwetCore
import SwiftUI

/// The closed island on a screen where the island itself is not. It shows the same and opens nothing: a click brings the
/// island over.
@MainActor
final class IslandCopy {
    let place: NotchGeometry
    let panel = CompanionPanel(
        level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3),
        behaviour: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle])

    init(model: IslandModel, place: NotchGeometry, press: @escaping () -> Void) {
        self.place = place
        let host = NSHostingView(rootView: IslandCopyView(model: model, place: place, press: press))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show() {
        panel.setFrame(place.frame(IslandLook.of(.closed, notch: place.notch, isReal: place.isReal).size), display: true)
        panel.orderFrontRegardless()
    }

    func close() { panel.orderOut(nil) }
}

private struct IslandCopyView: View {
    let model: IslandModel
    let place: NotchGeometry
    let press: () -> Void

    var body: some View {
        let look = IslandLook.of(.closed, notch: place.notch, isReal: place.isReal)
        let outline = IslandOutline(width: look.size.width, height: look.size.height, radius: look.radius)
        ZStack(alignment: .top) {
            outline.fill(Ink.island)
            ClosedBar(model: model, place: place, press: press)
        }
        .frame(width: look.size.width, height: look.size.height, alignment: .top)
        .contentShape(outline)
        .onClick(press)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, L10n.locale)
    }
}
