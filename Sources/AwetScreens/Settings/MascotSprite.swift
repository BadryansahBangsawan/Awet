import AwetUI
import SwiftUI

/// A mascot standing on the bottom edge of its frame. It wakes only when its next frame is due, and only on screen.
struct MascotSprite: View {
    let sheet: MascotSheet
    var play = MascotPlay(loop: "santai")
    /// Points per art pixel.
    let pixel: CGFloat
    /// False for a picture that only illustrates: it shows the still frame and costs nothing.
    var moves = true
    /// Shown with Reduce Motion, while the window is hidden and in snapshots.
    var stillState = "santai"
    var stillFrame = 0
    /// Frames ahead of the shared clock, so a group does not breathe in step.
    var shift = 0
    /// Water in the jar, 0...1.
    var water = 0.7
    @State private var started = Date()
    @Environment(\.isStill) private var isStill: Bool
    @Environment(\.displayScale) private var displayScale: CGFloat

    var body: some View {
        Group {
            if isStill || !moves {
                picture(stillState, stillFrame)
            } else {
                TimelineView(SpriteSchedule(start: origin, fps: fps)) { context in
                    let now = shown(at: context.date)
                    picture(now.state, now.frame)
                }
            }
        }
        .frame(width: CGFloat(sheet.width) * pixel, height: CGFloat(sheet.info.baseline + 1) * pixel, alignment: .top)
        .onChange(of: play) { started = Date() }
        .accessibilityHidden(true)
    }

    /// Loops share one clock so a whole grid wakes together; a one-off starts when it is asked for.
    private var origin: Date { play.once == nil ? Date(timeIntervalSinceReferenceDate: 0) : started }

    private func rate(_ state: String) -> Double { MascotPlay.fps(sheet.info.states[state]?.fps ?? 6) }
    private var fps: Double { max(rate(play.loop), play.once.map(rate) ?? 0) }

    private func shown(at date: Date) -> (state: String, frame: Int) {
        let intro = play.once.map { (frames: sheet.count($0), fps: rate($0)) }
        let elapsed = date.timeIntervalSince(origin) + Double(shift) / rate(play.loop)
        return play.frame(at: elapsed, once: intro, loop: (sheet.count(play.loop), rate(play.loop)))
    }

    private func picture(_ state: String, _ frame: Int) -> some View {
        let whole: Bool = (pixel * displayScale).truncatingRemainder(dividingBy: 1) == 0
        // The jump leaves the floor in the middle of the row.
        let lift: CGFloat = state == "lompat" && (3...5).contains(frame) ? 6 * pixel : 0
        return Canvas { context, _ in
            guard let image = sheet.image(state, frame) else { return }
            if let jar = sheet.jar(state, frame) {
                let glass = CGRect(x: jar.minX * pixel, y: jar.minY * pixel, width: jar.width * pixel, height: jar.height * pixel)
                context.fill(Path(glass), with: .color(Color(hex: sheet.info.glass)))
                let rows = (min(1, max(0, water)) * jar.height).rounded()
                context.fill(
                    Path(CGRect(x: glass.minX, y: glass.maxY - rows * pixel, width: glass.width, height: rows * pixel)),
                    with: .color(Color(hex: sheet.info.water)))
            }
            context.draw(
                Image(decorative: image, scale: 1).interpolation(whole ? .none : .medium),
                in: CGRect(x: 0, y: 0, width: CGFloat(sheet.width) * pixel, height: CGFloat(sheet.height) * pixel))
        }
        .frame(width: CGFloat(sheet.width) * pixel, height: CGFloat(sheet.height) * pixel)
        .offset(y: -lift)
    }
}

private struct SpriteSchedule: TimelineSchedule {
    let start: Date
    let fps: Double

    func entries(from date: Date, mode: Mode) -> AnyIterator<Date> {
        var tick = max(0, (date.timeIntervalSince(start) * fps).rounded(.down))
        return AnyIterator {
            defer { tick += 1 }
            return start.addingTimeInterval(tick / fps)
        }
    }
}

extension Color {
    /// "#RRGGBB" from a sprite sheet. Sheets carry their own colours in both appearances.
    fileprivate init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// The mascot on a round patch of sand, as the object of the Maskot tile. It waves under the pointer.
struct MascotCoin: View {
    let id: String
    @Environment(\.isHovered) private var isHovered: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Circle().fill(Color.sand1)
            if let sheet = MascotSheet.cached(id) {
                MascotSprite(sheet: sheet, play: MascotPlay(loop: isHovered ? "butuh" : "santai"), pixel: 1, moves: isHovered)
                    .padding(.bottom, 7)
            }
        }
        .frame(width: 82, height: 82)
    }
}
