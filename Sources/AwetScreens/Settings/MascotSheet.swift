import AwetCore
import AwetUI
import CoreGraphics
import Foundation

/// One sprite sheet from `Resources/mascots`: `<id>.json` says how `<id>.png` is laid out.
@MainActor
final class MascotSheet {
    struct Info: Decodable {
        struct Row: Decodable {
            var row: Int
            var frames: Int
            var fps: Double
            var loop: Bool
        }
        var id: String
        var name: String
        var cell: [Int]
        /// The floor line, in cell pixels from the top.
        var baseline: Int
        var glass: String
        var water: String
        var states: [String: Row]
        /// Per state, the water area of the jar in each frame as [x, y, width, height].
        var jar: [String: [[Int]]]
    }

    /// The order of the design.
    static let ids = [
        "oyen", "tobi", "luna", "sekar", "jamu", "pelita", "selam", "duri", "mendung", "bip", "sengat", "ki-ombak", "tala",
        "bang-adon",
    ]

    let info: Info
    private let frames: [String: [CGImage]]

    var width: Int { info.cell[0] }
    var height: Int { info.cell[1] }

    /// The pixels the island uses too; holding them here keeps them decoded once.
    private let art: SheetImage

    private static func info(_ id: String, folder: URL) -> Info? {
        guard let json = try? Data(contentsOf: folder.appendingPathComponent("\(id).json")),
            let info = try? JSONDecoder().decode(Info.self, from: json), info.cell.count == 2
        else { return nil }
        return info
    }

    /// The mascot's name, without loading its pictures.
    static func name(_ id: String) -> String? { info(id, folder: AwetResources.url("mascots"))?.name }

    init?(id: String, folder: URL) {
        guard let info = Self.info(id, folder: folder), let art = SheetImage.load(folder.appendingPathComponent("\(id).png"))
        else { return nil }
        let image = art.image
        let w = info.cell[0], h = info.cell[1]
        var frames: [String: [CGImage]] = [:]
        for (name, row) in info.states {
            let cut = (0..<row.frames).compactMap { image.cropping(to: CGRect(x: $0 * w, y: row.row * h, width: w, height: h)) }
            guard cut.count == row.frames, row.frames > 0, (row.row + 1) * h <= image.height, row.frames * w <= image.width
            else { return nil }
            frames[name] = cut
        }
        self.art = art
        self.info = info
        self.frames = frames
    }

    private struct Holder { weak var sheet: MascotSheet? }
    private static var shared: [String: Holder] = [:]

    /// Cut frames are shared while a view holds them and freed after.
    static func cached(_ id: String) -> MascotSheet? {
        if let sheet = shared[id]?.sheet { return sheet }
        let sheet = MascotSheet(id: id, folder: AwetResources.url("mascots"))
        shared[id] = Holder(sheet: sheet)
        return sheet
    }

    func count(_ state: String) -> Int { frames[state]?.count ?? 0 }

    func image(_ state: String, _ frame: Int) -> CGImage? {
        guard let list = frames[state], !list.isEmpty else { return nil }
        return list[min(max(0, frame), list.count - 1)]
    }

    func jar(_ state: String, _ frame: Int) -> CGRect? {
        guard let list = info.jar[state], !list.isEmpty else { return nil }
        let r = list[min(max(0, frame), list.count - 1)]
        return r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) : nil
    }
}

/// What a mascot plays: an optional state once, then a state over and over with a pause between rounds.
struct MascotPlay: Equatable {
    var once: String?
    var loop: String
    var pause: Double = 0

    /// Sprites never move faster than this.
    static let fastest = 12.0

    static func fps(_ rowFPS: Double) -> Double { min(fastest, max(1, rowFPS)) }

    /// Which frame shows `elapsed` seconds after the start.
    func frame(at elapsed: Double, once intro: (frames: Int, fps: Double)?, loop body: (frames: Int, fps: Double)) -> (state: String, frame: Int) {
        var t = max(0, elapsed)
        if let once, let intro, intro.frames > 0 {
            let length = Double(intro.frames) / intro.fps
            if t < length { return (once, min(intro.frames - 1, Int(t * intro.fps + 1e-4))) }
            t -= length
        }
        let frames = max(1, body.frames)
        let round = Double(frames) / body.fps + pause
        let local = t.truncatingRemainder(dividingBy: round)
        let index = Int(local * body.fps + 1e-4)
        return (loop, index < frames ? index : 0)
    }
}

/// Seven sizes, in points per art pixel. The figure is about 60 art pixels tall, so 90 to 300 points.
enum MascotSize {
    static let steps: [CGFloat] = [1.5, 2, 2.5, 3, 3.5, 4, 5]

    static func clamp(_ step: Int) -> Int { min(max(step, 0), steps.count - 1) }

    /// One art pixel is a whole number of screen pixels, so edges stay sharp.
    static func points(step: Int, scale: CGFloat) -> CGFloat {
        max(1, (steps[clamp(step)] * max(1, scale)).rounded()) / max(1, scale)
    }
}
