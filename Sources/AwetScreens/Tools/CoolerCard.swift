import AwetUI
import SwiftUI

/// The dark card of the hero with the rig at its lower right, larger in a larger window.
struct CoolerCard<Content: View>: View {
    let size: CGSize
    let isConnected: Bool
    var fanTurns = false
    @ViewBuilder let content: Content
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        let scale: CGFloat = min(size.width / CoolerRig.design.width, size.height / CoolerRig.design.height)
        ZStack(alignment: .topLeading) {
            Color.tank
            // Higher than the drawing, so the lid runs on to the top of the card.
            CoolerRig(
                size: CGSize(width: size.width, height: CoolerRig.design.height * scale), isConnected: isConnected,
                fanTurns: fanTurns, mayMove: !isStill)
                .frame(width: size.width, height: size.height, alignment: .bottom)
            content
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
    }
}
