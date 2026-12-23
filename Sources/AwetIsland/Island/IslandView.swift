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
        .animation(isStill || reduceMotion ? nil : Motion.morph, value: model.isWide)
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

/// Mascot left of the camera, the one number that matters right of it.
struct ClosedBar: View {
    let model: IslandModel

    var body: some View {
        HStack(spacing: 7) {
            SpriteView(sheet: model.sheet, state: model.mood.sprite, quota: model.facts.lowestQuota, pixel: 0.5, headOnly: true)
            let active = model.facts.working.count + model.facts.waiting.count
            if active > 0 { Text("\(active)").contentTransition(.numericText()) }
            Spacer(minLength: model.notch.notch.width)
            trailing
        }
        .font(.awet(13, .semibold))
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 14)
        .frame(height: model.notch.notch.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open() }
        .help(t("Klik buat buka"))
    }

    @ViewBuilder
    private var trailing: some View {
        if let session = model.facts.waiting.first ?? model.facts.working.first {
            HStack(spacing: 6) {
                if session.state == .needsYou { Circle().fill(Ink.float).frame(width: 8, height: 8) } else { BrandMark(session.tool).view(15) }
                Ticking(model: model, every: 60) { Text(Fmt.duration($0.timeIntervalSince(session.since))) }
            }
        } else if model.timer.isRunning {
            HStack(spacing: 6) {
                VesselGlyph(kind: .timer)
                Ticking(model: model, every: 60) { Text("\(Int((model.timer.left(at: $0) / 60).rounded(.up)))m") }
            }
        } else if let quota = model.facts.shownQuota?.shown {
            Text(Words.percent(quota.remaining)).foregroundStyle(quota.remaining <= Quota.low ? Ink.floatText : Ink.text)
                .contentTransition(.numericText())
        } else if let reading = model.services.battery.status?.reading {
            HStack(spacing: 6) {
                Icon(.batteryMedium, size: 17)
                Text(Words.battery(reading))
            }
        }
    }

    private var label: String {
        var parts = [t("Awet"), model.mood.words]
        if let left = model.facts.shownQuota?.shown?.remaining { parts.append(t("kuota %@", Words.percent(left))) }
        return parts.joined(separator: ", ")
    }
}

private struct VesselGlyph: View {
    let kind: VesselKind
    var body: some View { IslandVessel(kind, size: 15, level: 0.6) }
}
