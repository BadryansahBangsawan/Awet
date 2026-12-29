import AwetCore
import AwetUI
import SwiftUI

struct IslandView: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = model.look
        let outline = IslandOutline(width: look.size.width, height: look.size.height, radius: look.radius)
        ZStack(alignment: .top) {
            outline.fill(Ink.island)
            ZStack(alignment: .top) { content }
                .frame(width: look.size.width, height: look.size.height, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(outline)
        .contentShape(outline)
        .contextMenu { IslandMenu(model: model) }
        .animation(isStill ? nil : reduceMotion ? .easeOut(duration: 0.12) : Motion.morph, value: model.stage)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, L10n.locale)
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .hidden:
            EmptyView()
        case .closed, .hint:
            ClosedBar(model: model)
                .padding(.top, model.stage == .hint ? 3 : 0)
                // The whole island, up to the edge of the screen, where a pointer lands by itself.
                .frame(maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .onClick { model.open() }
                .transition(change(0.9))
        case .news(let news):
            NewsView(model: model, news: news).id(news.id).transition(change(0.86))
        case .open(let tab):
            OpenView(model: model, tab: tab).transition(change(0.92))
        }
    }

    private func change(_ scale: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .scale(scale: scale, anchor: .top).combined(with: .opacity).animation(Motion.morph.delay(0.05)),
            removal: .opacity.animation(.easeOut(duration: 0.1)))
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
