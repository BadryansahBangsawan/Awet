import AwetCore
import AwetUI
import SwiftUI

/// The dark card with the jar, the soil, the roots and what hangs from them.
struct SoilView: View {
    let uninstall: UninstallModel
    let size: CGSize
    let showPaths: (RootTile) -> Void
    let showReasons: () -> Void

    @State private var scene = RootScene()
    @Environment(\.isStill) private var isStill: Bool

    private var geometry: RootGeometry { RootGeometry(size: size) }
    private static let soil: [Color] = [.sand1, .sand2, .sand4]

    /// A finding at its place, with what is drawn for it right now.
    private struct Placed: Identifiable {
        var tile: RootTile
        var column: Int
        var x: CGFloat
        var mark: Mark
        var id: String { "\(tile.id).\(mark)" }
    }
    private enum Mark { case tick, kept, pulled, left }

    var body: some View {
        let _ = scene.frame
        let placed = placements
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in ground(context, placed) }
                .accessibilityHidden(true)
            ForEach(placed) { item in finding(item) }
            jar
            Canvas { context, _ in grains(context) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            centre
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .onAppear { start() }
        .onDisappear { scene.settle() }
        .onChange(of: isStill) {
            scene.isStill = isStill
            scene.wake()
        }
        .onChange(of: uninstall.phase) { follow() }
        .onChange(of: uninstall.ticked) { slacken(animated: true) }
    }

    // MARK: Motion

    private func start() {
        scene.isStill = isStill
        slacken(animated: false)
        switch uninstall.phase {
        case .scanning: scene.enter(.scanning)
        case .choosing:
            if uninstall.hasGrown || isStill { scene.jump(to: .resting) } else { scene.enter(.growing) }
            uninstall.hasGrown = true
        case .removing: scene.enter(.straining)
        case .settled: scene.jump(to: .pulled)
        }
    }

    private func follow() {
        switch uninstall.phase {
        case .scanning: scene.enter(.scanning)
        case .choosing:
            slacken(animated: false)
            if isStill { scene.jump(to: .resting) } else { scene.enter(.growing) }
            uninstall.hasGrown = true
        case .removing: scene.enter(.straining)
        case .settled:
            if uninstall.outcome == .failed || isStill {
                scene.jump(to: uninstall.outcome == .failed ? .resting : .pulled)
            } else {
                scene.enter(.pulling)
                spillFromPulled()
            }
        }
    }

    private func slacken(animated: Bool) {
        for tile in uninstall.tiles.joined() { scene.setSlack(tile.id, !uninstall.isTicked(tile), animated: animated) }
    }

    private func spillFromPulled() {
        let layers = uninstall.tiles
        for (l, tiles) in layers.enumerated() {
            for (i, tile) in tiles.enumerated() where uninstall.pulledTileIDs.contains(tile.id) {
                let y = geometry.layerY(tile.layer) + 60
                scene.spill(at: CGPoint(x: geometry.x(i, of: layers[l].count), y: y), count: 12, width: 46, layer: l)
            }
        }
        scene.spill(at: CGPoint(x: geometry.centre, y: geometry.layerY(.surface)), count: 30, width: 110, layer: 1)
    }

    // MARK: Places

    private var showsResult: Bool {
        uninstall.outcome == .clean || uninstall.outcome == .partial
    }

    private var placements: [Placed] {
        guard showsResult else {
            let mark: Mark = uninstall.outcome == .failed ? .left : .tick
            return uninstall.tiles.flatMap { tiles in
                tiles.enumerated().map { i, tile in
                    let failedKeep = mark == .left && !uninstall.isTicked(tile)
                    return Placed(tile: tile, column: i, x: geometry.x(i, of: tiles.count), mark: failedKeep ? .kept : mark)
                }
            }
        }
        var result: [Placed] = []
        let original = uninstall.tiles, kept = uninstall.keptTiles, left = uninstall.remainingTiles
        for l in 0..<3 {
            // What stays moves aside while the rest is pulled out.
            let stays = left[l].map { ($0, Mark.left) } + kept[l].map { ($0, Mark.kept) }
            for (i, entry) in stays.enumerated() {
                let to = geometry.settledX(i, of: stays.count)
                let before = original[l].firstIndex { $0.kind == entry.0.kind && $0.sure == entry.0.sure }
                let from = before.map { geometry.x($0, of: original[l].count) } ?? to
                let done = scene.pull(layer: 0)
                result.append(Placed(tile: entry.0, column: before ?? i, x: from + (to - from) * done, mark: entry.1))
            }
            for (i, tile) in original[l].enumerated() where uninstall.pulledTileIDs.contains(tile.id) && scene.mode != .pulled {
                result.append(Placed(tile: tile, column: i, x: geometry.x(i, of: original[l].count), mark: .pulled))
            }
        }
        return result
    }

    /// Where the pulled end of a root is dragged to, and how far out it is.
    private func drag(_ item: Placed) -> (offset: CGSize, out: Double) {
        guard item.mark == .pulled else { return (.zero, 0) }
        let layer = item.tile.layer
        let out = scene.pull(layer: layer.rawValue)
        let dx = (geometry.centre - item.x) * out
        let dy = (geometry.layerY(.surface) - 30 - geometry.layerY(layer) - 18) * out - scene.lift
        return (CGSize(width: dx, height: dy), out)
    }

    // MARK: Ground and roots

    private func ground(_ context: GraphicsContext, _ placed: [Placed]) {
        let width = size.width
        for layer in RootLayer.allCases {
            let y = geometry.layerY(layer)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height + 9))
            for i in 0...48 {
                let q = Double(i) / 48
                let wave = (layer == .deep ? 1.0 : -1.0) * 2.25 * sin(q * 4 * .pi)
                let bulge = -scene.heave * exp(-pow((q - 0.5) * 5, 2)) * (layer == .surface ? 1 : 0.3)
                path.addLine(to: CGPoint(x: width * q, y: y + wave + bulge))
            }
            path.addLine(to: CGPoint(x: width, y: size.height + 9))
            context.fill(path, with: .color(Self.soil[layer.rawValue]))
        }
        if scene.mode == .scanning { probes(context) }
        for item in placed where item.mark != .kept { root(context, item) }
    }

    private func probes(_ context: GraphicsContext) {
        let top = geometry.layerY(.surface) - 2
        for (i, reach) in [(-190.0, 120.0), (-96, 200), (0, 250), (88, 170), (178, 130)].enumerated() {
            let grown = scene.isStill ? 0.7 : scene.probe(i)
            var path = Path()
            let start = CGPoint(x: geometry.centre + reach.0 * 0.1, y: top)
            path.move(to: start)
            path.addCurve(
                to: CGPoint(x: geometry.centre + reach.0, y: top + reach.1),
                control1: CGPoint(x: start.x + reach.0 * 0.15, y: top + reach.1 * 0.5),
                control2: CGPoint(x: geometry.centre + reach.0 * 0.6, y: top + reach.1 * 0.55))
            context.stroke(
                path.trimmedPath(from: 0, to: grown), with: .color(.onWater),
                style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    private func root(_ context: GraphicsContext, _ item: Placed) {
        let layer = item.tile.layer
        let grown = scene.growth(layer: layer.rawValue, column: item.column)
        guard grown > 0 else { return }
        let slack = item.mark == .left ? 0 : scene.slack(item.tile.id)
        let (offset, out) = drag(item)
        let root = geometry.root(
            to: item.x, layer: layer, slack: item.tile.sure ? slack : 0, pull: offset, lift: item.mark == .pulled ? scene.lift : 0,
            sway: scene.sway(layer: layer.rawValue, column: item.column))
        let path = root.path.trimmedPath(from: 0, to: max(0, grown * (1 - out)))
        let taut = max(0, min(1, 1 - slack))
        if taut > 0.01 {
            context.stroke(
                path, with: .color(.onWater.opacity(taut)),
                style: StrokeStyle(lineWidth: 4 - Double(layer.rawValue) * 0.6, lineCap: .round))
        }
        if taut < 0.99 {
            context.stroke(
                path, with: .color(.onWater.opacity(0.45 * (1 - taut))),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 7]))
        }
    }

    private func grains(_ context: GraphicsContext) {
        let colors: [Color] = [.sand3, .sand4, .sand5]
        for grain in scene.grains {
            var faded = context
            faded.opacity = max(0, 1 - grain.age / 0.9)
            let r = grain.radius
            faded.fill(
                Path(ellipseIn: CGRect(x: grain.position.x - r, y: grain.position.y - r, width: r * 2, height: r * 2)),
                with: .color(colors[grain.layer]))
        }
    }

    // MARK: Findings

    private func finding(_ item: Placed) -> some View {
        let layer = item.tile.layer
        let shown = scene.appearance(layer: layer.rawValue, column: item.column)
        let (offset, out) = drag(item)
        let origin = geometry.tileOrigin(x: item.x, layer: layer)
        let look = RootLook(tile: item.tile, app: uninstall.app)
        let tickLeft = item.x < geometry.centre - 40 || (abs(item.x - geometry.centre) <= 40 && layer == .root)
        return FindingView(
            look: look, isTicked: uninstall.isTicked(item.tile), tickLeft: tickLeft,
            ground: Self.soil[layer.rawValue], isLeft: item.mark == .left,
            showsTick: item.mark == .tick && shown > 0.9 && !uninstall.app.isProtected, showsText: shown > 0.9 && out < 0.05,
            canTick: uninstall.phase == .choosing && !uninstall.app.isProtected,
            scale: shown * (1 - out * 0.6), pathCount: item.tile.paths.count,
            toggle: { uninstall.toggle(item.tile) },
            showPaths: { showPaths(item.tile) }
        )
        .opacity(shown > 0 ? 1 - max(0, out - 0.8) * 5 : 0)
        .offset(x: origin.x + offset.width, y: origin.y + offset.height)
    }

    // MARK: Jar and number

    @ViewBuilder private var jar: some View {
        if !(uninstall.removedTheApp && scene.lift >= 420) {
            let lift = uninstall.removedTheApp ? scene.lift : 0
            let p = scene.mode == .pulling ? min(1, scene.time / 0.9) : 0
            Jar(bundleID: uninstall.app.bundleID, url: uninstall.app.url, size: RootGeometry.jarSize, level: 58)
                .rotationEffect(.radians(scene.wiggle * 0.012), anchor: .bottom)
                .offset(x: geometry.centre - RootGeometry.jarSize / 2 + scene.wiggle, y: 9 - lift - 6 * sin(p * .pi))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var centre: some View {
        if showsResult {
            let entered = scene.tally
            let count = uninstall.remainingCount
            let leftmost = placements.map(\.x).min() ?? size.width
            let x = min(size.width * 292 / 684, max(100, leftmost - 70 - 192))
            VStack(spacing: 0) {
                Text(Fmt.number(Double(count))).font(.awet(104)).kerning(-2).monospacedDigit().frame(height: 122)
                Text(t("File tertinggal")).font(.value)
                if uninstall.outcome == .partial {
                    PillButton(t("Kenapa?"), icon: .circleHelp, height: 34, action: showReasons).padding(.top, 12)
                }
            }
            .foregroundStyle(Color.onWater)
            .fixedSize()
            .scaleEffect(0.8 + 0.2 * entered)
            .opacity(entered)
            .position(x: x, y: geometry.layerY(.deep) + 79 + (uninstall.outcome == .partial ? 23 : 0))
        } else if uninstall.outcome == .failed {
            PillButton(t("Kenapa gagal?"), icon: .circleHelp, height: 36, action: showReasons)
                .position(x: size.width - 100, y: 36)
        }
    }
}
