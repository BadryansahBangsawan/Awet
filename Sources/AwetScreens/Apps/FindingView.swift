import AwetCore
import AwetUI
import SwiftUI

/// Object, size and word at the tip of a root. The whole thing is the tick.
struct FindingView: View {
    let look: RootLook
    let isTicked: Bool
    let tickLeft: Bool
    let ground: Color
    let isLeft: Bool
    let showsTick: Bool
    let showsText: Bool
    let canTick: Bool
    let scale: Double
    let pathCount: Int
    let toggle: () -> Void
    let showPaths: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if canTick {
                Button(action: toggle) { picture }
                    .buttonStyle(AwetPress(radius: 12, hoverScale: 1.04))
                    .tip("\(look.name) \(look.value)", look.reason)
                    .accessibilityRepresentation {
                        Toggle("\(look.name), \(look.value)", isOn: Binding(get: { isTicked }, set: { _ in toggle() }))
                            .toggleStyle(.checkbox)
                            .accessibilityHint(look.reason)
                    }
            } else {
                picture
                    .tip("\(look.name) \(look.value)", look.reason)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(look.name), \(look.value)")
                    .accessibilityHint(look.reason)
            }
            if showsText, pathCount > 1 {
                Button(action: showPaths) {
                    HStack(spacing: 2) {
                        Icon(.folderOpen, size: 13, color: .onWater)
                        Text(Fmt.number(Double(pathCount))).font(.awet(11)).foregroundStyle(Color.onWater)
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 20)
                    .background(Color.onWater.opacity(0.1), in: Capsule(style: .circular))
                }
                .buttonStyle(AwetPress(radius: 10, hoverScale: 1.1))
                .tip(t("Lihat %ld lokasinya", pathCount))
                .offset(x: tickLeft ? 99 : 6, y: 22)
            }
        }
        .contextMenu {
            if pathCount > 0 { Button(t("Lihat lokasinya"), action: showPaths) }
        }
    }

    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Vessel(solid: look.vessel, size: 50, body: .onWater, detail: ground)
                .scaleEffect(scale)
                .offset(x: 45)
            if showsText {
                VStack(spacing: 0) {
                    Text(look.value).font(.awet(14)).frame(height: 17)
                    Text(look.name).font(.awet(12, .medium)).frame(height: 16)
                }
                .foregroundStyle(Color.onWater)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: RootGeometry.tileSize.width)
                .offset(y: 53)
            }
            if showsTick {
                TickMark(isOn: isTicked, outline: .onWater).offset(x: tickLeft ? 23 : 99)
            }
            if isLeft {
                Icon(.triangleAlert, size: 14, color: .onWater)
                    .frame(width: 24, height: 24)
                    .background(Color.float, in: Circle())
                    .offset(x: tickLeft ? 20 : 96, y: -2)
            }
        }
        .frame(width: RootGeometry.tileSize.width, height: RootGeometry.tileSize.height, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}
