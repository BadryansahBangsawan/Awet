import AwetCore
import AwetUI
import SwiftUI

struct IslandView: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = model.look
        IslandBody(width: look.size.width, height: look.size.height, radius: look.radius) { content }
            .contextMenu { IslandMenu(model: model) }
            .animation(isStill ? nil : reduceMotion ? .easeOut(duration: 0.12) : isUnfolding ? Motion.unfold : Motion.fold, value: model.stage)
            .environment(\.colorScheme, .dark)
            .environment(\.locale, L10n.locale)
    }

    private var isUnfolding: Bool {
        switch model.stage {
        case .hidden, .closed, .hint: false
        case .news, .open: true
        }
    }

    @ViewBuilder
    private var content: some View {
        let size = model.look.size
        switch model.stage {
        case .hidden:
            EmptyView()
        case .closed, .hint:
            // As wide as the shape is right now: the logo and the number ride on its edges.
            ClosedBar(model: model)
                .padding(.top, model.stage == .hint ? 3 : 0)
                // The whole island, up to the edge of the screen, where a pointer lands by itself.
                .frame(maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .onClick { model.open() }
                .transition(fade(in: .easeOut(duration: 0.18).delay(0.13), out: .easeOut(duration: 0.1)))
        case .news(let news):
            NewsView(model: model, news: news).id(news.id).modifier(GrowsWithIsland(size: size)).transition(fadesWithShape)
        case .open(let tab):
            OpenView(model: model, tab: tab).modifier(GrowsWithIsland(size: size)).transition(fadesWithShape)
        }
    }

    /// Seen while the shape still moves, on both ways.
    private var fadesWithShape: AnyTransition { fade(in: .easeOut(duration: 0.2).delay(0.03), out: .easeIn(duration: 0.15)) }

    private func fade(in coming: Animation, out leaving: Animation) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.animation(coming), removal: .opacity.animation(leaving))
    }
}

/// The island at this moment of its movement, with what is in it cut to its shape.
private struct IslandBody<Content: View>: View, Animatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
    @ViewBuilder var content: Content

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(width, AnimatablePair(height, radius)) }
        set { (width, height, radius) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    var body: some View {
        let outline = IslandOutline(width: width, height: height, radius: radius)
        ZStack(alignment: .top) {
            outline.fill(Ink.island)
            // Without a stack of its own, what leaves is gone at once.
            ZStack(alignment: .top) { content }.environment(\.islandWidth, width)
        }
        .frame(width: max(0, width), height: max(0, height), alignment: .top)
        .clipShape(outline)
        .contentShape(outline)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Laid out once at the size it has in the end, and drawn as large as the shape is meanwhile, so both move as one body.
private struct GrowsWithIsland: ViewModifier, Animatable {
    var size: CGSize
    @Environment(\.islandWidth) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From page to page the size moves on the same spring as the shape, so nothing is drawn larger or smaller there.
    nonisolated var animatableData: CGSize.AnimatableData {
        get { size.animatableData }
        set { size.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content
            .frame(width: size.width, height: size.height, alignment: .top)
            .scaleEffect(reduceMotion ? 1 : (width ?? size.width) / max(1, size.width), anchor: .top)
    }
}

private struct IslandWidthKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    /// How wide the island is drawn right now.
    fileprivate var islandWidth: CGFloat? {
        get { self[IslandWidthKey.self] }
        set { self[IslandWidthKey.self] = newValue }
    }
}

/// The same few things under a right click, whatever the island shows.
struct IslandMenu: View {
    let model: IslandModel

    var body: some View {
        let preferences = model.services.preferences
        Button(model.isPinned ? t("Lepas sematan") : t("Sematkan biar tetap kebuka")) { model.setPinned(!model.isPinned) }
        Toggle(
            t("Selalu tampil"),
            isOn: Binding(
                get: { preferences.islandPresence == .always }, set: { preferences.islandPresence = $0 ? .always : .auto }))
        if model.stage.isOpen { Button(t("Tutup")) { model.close() } }
        Divider()
        Button(t("Setelan island")) { model.leave(for: "settings.islandBehaviour") }
    }
}

/// Gives its content the time, again and again only while it is on screen.
struct Ticking<Content: View>: View {
    let model: IslandModel
    let every: TimeInterval
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.isStill) private var isStill

    var body: some View {
        if isStill { content(model.now()) } else { TimelineView(.periodic(from: .now, by: every)) { content($0.date) } }
    }
}

/// The logo of the AI tool in use left of the camera, what is left of its quota right of it. The news has the same row on top.
struct UsageRow: View {
    let facts: CompanionFacts
    let tool: AgentTool
    var gap: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let left = facts.shownQuota?.shown?.remaining
        HStack(spacing: 0) {
            // OpenAI's file has a wide margin around the mark; drawn larger, both logos look the same size.
            BrandMark(tool).view(tool == .codex ? 27 : 18)
                .frame(width: 18, height: 18)
                .id(tool)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
            Spacer(minLength: gap)
            Text(left.map(Words.percent) ?? "–")
                .foregroundStyle(left.map { $0 <= Quota.low } == true ? Ink.floatText : Ink.text)
                .contentTransition(.numericText())
        }
        .motion(Motion.settle, value: tool)
        .motion(Motion.settle, value: left)
    }

    static func words(_ facts: CompanionFacts, _ tool: AgentTool) -> String {
        guard let left = facts.shownQuota?.shown?.remaining else { return t("Kuota %@ belum kebaca.", Words.short(tool)) }
        return t("Sisa kuota %@: %@", Words.short(tool), Words.percent(left))
    }
}

/// The usage of the AI tool in use, or what goes on right now when the user prefers that. Without any AI tool: the mascot, and
/// the timer or the battery.
struct ClosedBar: View {
    let model: IslandModel
    /// Of another screen, for the copy that stands there.
    var place: NotchGeometry?
    /// What a click does there.
    var press: (() -> Void)?
    private var camera: CGRect { (place ?? model.notch).notch }

    var body: some View {
        let activity = model.activity
        let tool = activity == nil ? model.facts.usedTool : nil
        let fact: String? = activity.map(words) ?? tool.map { UsageRow.words(model.facts, $0) }
        Group {
            if let activity { going(activity) } else if let tool { UsageRow(facts: model.facts, tool: tool, gap: camera.width) } else { withoutAgents }
        }
        .font(.awet(13, .semibold))
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 14)
        .frame(height: camera.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([t("Awet"), model.mood.words, fact].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let press { press() } else { model.open() } }
        .help(fact ?? "")
    }

    private func words(_ activity: LiveActivity) -> String {
        switch activity {
        case .timer: t("Timer jalan")
        case .song(let track): "\(track.title), \(track.artist)"
        case .awake: t("Mac tetap melek")
        case .cooling(let degrees): t("Pendingin jalan, chip %@", "\(degrees)°")
        }
    }

    /// One object left of the camera, one short fact right of it.
    private func going(_ activity: LiveActivity) -> some View {
        HStack(spacing: 0) {
            switch activity {
            case .timer: IslandVessel(.timer, size: 18, level: 0.6)
            case .song(let track):
                if track.app == .spotify { BrandMark.spotify.view(18) } else { Icon(.music, size: 17) }
            case .awake: IslandVessel(.laptop, size: 18, level: 1)
            case .cooling: Icon(.fan, size: 17).foregroundStyle(Ink.water)
            }
            Spacer(minLength: camera.width)
            switch activity {
            case .timer: Ticking(model: model, every: 15) { Text(Self.minutes(model.timer.left(at: $0))) }
            case .song: SongBars()
            case .cooling(let degrees): Text(verbatim: "\(degrees)°").contentTransition(.numericText())
            case .awake:
                let control = model.models.control
                if control.ends == nil { Icon(.infinity, size: 17) } else {
                    Ticking(model: model, every: 15) { Text(Self.minutes(control.left(at: $0))) }
                }
            }
        }
    }

    /// "12m". Up to three hours of timer still fit beside the camera.
    static func minutes(_ seconds: TimeInterval) -> String { "\(Int((seconds / 60).rounded(.up)))m" }

    private var withoutAgents: some View {
        HStack(spacing: 7) {
            SpriteView(sheet: model.sheet, state: model.mood.sprite, quota: nil, pixel: 0.5, headOnly: true)
            Spacer(minLength: camera.width)
            if model.timer.isRunning {
                HStack(spacing: 6) {
                    VesselGlyph(kind: .timer)
                    Ticking(model: model, every: 60) { Text("\(Int((model.timer.left(at: $0) / 60).rounded(.up)))m") }
                }
            } else if let reading = model.services.battery.status?.reading {
                HStack(spacing: 6) {
                    Icon(.batteryMedium, size: 17)
                    Text(Words.battery(reading))
                }
            }
        }
    }
}

/// A song plays. The bars stand still: they would move all day long.
private struct SongBars: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach([7, 13, 9, 15] as [CGFloat], id: \.self) { Capsule().fill(Ink.water).frame(width: 3, height: $0) }
        }
        .frame(height: 16, alignment: .bottom)
    }
}

private struct VesselGlyph: View {
    let kind: VesselKind
    var body: some View { IslandVessel(kind, size: 15, level: 0.6) }
}
