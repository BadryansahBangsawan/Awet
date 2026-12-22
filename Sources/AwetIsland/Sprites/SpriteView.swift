import AwetUI
import SwiftUI

/// The mascot inside the island. It wakes only when a frame is due.
struct SpriteView: View {
    let sheet: SpriteSheet?
    let state: SpriteState
    let quota: Double?
    /// Points per art pixel.
    var pixel: CGFloat = 1
    /// Head only, for the closed island. Always the standing head: other poses move it out of the crop.
    var headOnly = false
    var animated = true
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The figure without the empty margin of the cell. Arms and tails may reach past it.
    static let figure = CGSize(width: 56, height: 64)

    var body: some View {
        let head = sheet?.head ?? CGRect(x: 17, y: 12, width: 46, height: 36)
        let size = headOnly ? head.size : Self.figure
        Group {
            if headOnly, let sheet {
                picture(sheet, .santai, 0)
            } else if let sheet, let row = sheet.info.row(state) {
                let player = SpritePlayer(state: state, row: row, at: 0)
                if animated, !isStill, !reduceMotion {
                    TimelineView(SpriteSchedule(player: player)) { picture(sheet, state, player.frame(at: $0.date.timeIntervalSinceReferenceDate)) }
                } else {
                    picture(sheet, state, 0)
                }
            } else {
                IslandVessel(.toples, size: size.height * pixel * 0.9, level: quota ?? 0, color: (quota ?? 1) <= Quota.low ? Ink.float : Ink.water)
            }
        }
        .frame(width: size.width * pixel, height: size.height * pixel, alignment: headOnly ? .topLeading : .bottom)
        .modifier(HeadClip(active: headOnly))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(_ sheet: SpriteSheet, _ state: SpriteState, _ frame: Int) -> some View {
        if let image = sheet.image(state, frame: frame, quota: quota) {
            let info = sheet.info
            let below = CGFloat(info.height - info.baseline) * pixel
            Image(decorative: image, scale: 1).resizable().interpolation(.none)
                .frame(width: CGFloat(info.width) * pixel, height: CGFloat(info.height) * pixel)
                .offset(x: headOnly ? -sheet.head.minX * pixel : 0, y: headOnly ? -sheet.head.minY * pixel : below)
        }
    }

    private struct HeadClip: ViewModifier {
        let active: Bool
        func body(content: Content) -> some View { if active { content.clipped() } else { content } }
    }
}

private struct SpriteSchedule: TimelineSchedule {
    let player: SpritePlayer
    func entries(from start: Date, mode: Mode) -> AnyIterator<Date> {
        var next: TimeInterval? = start.timeIntervalSinceReferenceDate
        return AnyIterator {
            guard let now = next else { return nil }
            next = player.nextChange(after: now)
            return Date(timeIntervalSinceReferenceDate: now)
        }
    }
}
