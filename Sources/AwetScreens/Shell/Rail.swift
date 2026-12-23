import AwetCore
import AwetUI
import SwiftUI

/// The dark rail. An orange cord runs down to a float that carries the name of the open room.
struct Rail: View {
    let height: CGFloat
    /// Real traffic lights sit here in the app; a snapshot draws them.
    let drawsLights: Bool
    @Environment(\.services) private var services: AppServices
    @Environment(\.isStill) private var isStill: Bool
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var bend: Double = 0

    static func y(of room: Room, height: CGFloat) -> CGFloat {
        guard room != .settings, let i = Room.allCases.firstIndex(of: room) else { return height - 72 }
        return 52 + 70 * CGFloat(i)
    }

    var body: some View {
        let target: CGFloat = Self.y(of: navigator.room, height: height)
        ZStack(alignment: .topLeading) {
            RailCord(y: target, bend: bend)
                .motion(Motion.slide, value: target)
            ForEach(Room.allCases) { room in
                RailButton(room: room, services: services)
                    .offset(y: Self.y(of: room, height: height) - 8)
            }
            RailFloat(y: target, stops: Room.allCases.map { (Self.y(of: $0, height: height), $0.title) })
                .motion(Motion.slide, value: target)
                .allowsHitTesting(false)
            if drawsLights { TrafficLights().offset(x: 18.5, y: 14) }
        }
        .frame(width: Metrics.railWidth, height: height, alignment: .topLeading)
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .circular))
        .onChange(of: navigator.room) { old, new in
            guard !isStill else { return }
            bend = Self.y(of: new, height: height) > Self.y(of: old, height: height) ? 9 : -9
            withAnimation(.interpolatingSpring(stiffness: 90, damping: 6)) { bend = 0 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Ruang"))
    }
}

private struct RailCord: View, Animatable {
    var y: CGFloat
    var bend: Double
    var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(y, bend) }
        set {
            y = newValue.first
            bend = newValue.second
        }
    }
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 42, y: 36))
            path.addQuadCurve(to: CGPoint(x: 42, y: y + 46), control: CGPoint(x: 42 + bend, y: (y + 82) / 2))
        }
        .stroke(Color.float, lineWidth: 1.5)
        .accessibilityHidden(true)
    }
}

private struct RailFloat: View, Animatable {
    var y: CGFloat
    let stops: [(CGFloat, String)]
    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }
    var body: some View {
        // The name changes as the float passes each room.
        let name: String = stops.min { abs($0.0 - y) < abs($1.0 - y) }?.1 ?? ""
        Text(name)
            .font(.awet(12, .bold))
            .foregroundStyle(Color.onWater)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 4)
            .frame(width: 74, height: 20)
            .background(Color.float, in: Capsule(style: .circular))
            .offset(x: 5, y: y + 40)
            .accessibilityHidden(true)
    }
}

private struct RailButton: View {
    let room: Room
    let services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator
    @Environment(\.isStill) private var isStill: Bool
    @State private var slosh: Double = 0

    var body: some View {
        let state = RailState(services)
        Button { navigator.open(room) } label: {
            ZStack(alignment: .topLeading) {
                Color.clear
                RailVessel(room: room, level: state.level, sand: state.hasSand ? 1 : 0, update: state.updates > 0 ? 1 : 0, slosh: slosh)
                    .motion(Motion.water, value: state)
                    .padding(.leading, 3)
                    .frame(width: 48, height: 38, alignment: .leading)
                    .background(Color.tank)
                    .offset(x: 18, y: 8)
            }
            .frame(width: Metrics.railWidth, height: 66)
        }
        .buttonStyle(AwetPress(radius: 12, hoverScale: 1.1))
        .onChange(of: navigator.room) {
            guard navigator.room == room, !isStill else { return }
            slosh = 1
            withAnimation(.interpolatingSpring(stiffness: 120, damping: 5)) { slosh = 0 }
        }
        .tip(room.title, state.detail(for: room))
        .accessibilityAddTraits(navigator.room == room ? .isSelected : [])
    }
}

/// What the rail vessels show.
struct RailState: Equatable {
    var level: Double
    var limit: Int?
    var junkBytes: Int64
    var hasSand: Bool
    var junk: JunkState
    var updates: Int

    @MainActor
    init(_ services: AppServices) {
        level = services.battery.status?.reading.level ?? 0
        limit = services.battery.status?.effectiveLimit
        junkBytes = services.cleanup.suggestedJunk.reduce(0) { $0 + $1.bytes }
        hasSand = junkBytes > 0
        junk = JunkState(services.cleanup)
        updates = services.apps.updates.value?.filter { $0.state != .done }.count ?? 0
    }

    func detail(for room: Room) -> String {
        switch room {
        case .battery: limit.map { t("%@%%, batas %@%%", Fmt.number(level), "\($0)") } ?? ""
        case .cleanup: hasSand ? t("%@ bisa dikuras", Fmt.bytes(junkBytes)) : junk.words
        case .apps: updates > 0 ? t("%@ app punya versi baru", "\(updates)") : ""
        default: ""
        }
    }
}

private struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(Color(.sRGB, red: 1, green: 95 / 255, blue: 87 / 255))
            Circle().fill(Color(.sRGB, red: 254 / 255, green: 188 / 255, blue: 46 / 255))
            Circle().fill(Color(.sRGB, red: 40 / 255, green: 200 / 255, blue: 64 / 255))
        }
        .frame(width: 47, height: 11)
        .accessibilityHidden(true)
    }
}
