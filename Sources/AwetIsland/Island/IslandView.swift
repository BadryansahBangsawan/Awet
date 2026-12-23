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

/// The usage of the AI tool in use. Without any AI tool: the mascot, and the timer or the battery.
struct ClosedBar: View {
    let model: IslandModel

    var body: some View {
        let tool = model.facts.usedTool
        Group {
            if let tool { UsageRow(facts: model.facts, tool: tool, gap: model.notch.notch.width) } else { withoutAgents }
        }
        .font(.awet(13, .semibold))
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 14)
        .frame(height: model.notch.notch.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([t("Awet"), model.mood.words] + (tool.map { [UsageRow.words(model.facts, $0)] } ?? [])).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open() }
        .help(tool.map { UsageRow.words(model.facts, $0) } ?? t("Klik buat buka"))
    }

    private var withoutAgents: some View {
        HStack(spacing: 7) {
            SpriteView(sheet: model.sheet, state: model.mood.sprite, quota: nil, pixel: 0.5, headOnly: true)
            Spacer(minLength: model.notch.notch.width)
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

private struct VesselGlyph: View {
    let kind: VesselKind
    var body: some View { IslandVessel(kind, size: 15, level: 0.6) }
}
