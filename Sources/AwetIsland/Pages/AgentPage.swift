import AwetCore
import AwetUI
import SwiftUI

struct AgentPage: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill
    private var agents: any AgentService { model.services.agents }

    var body: some View {
        Group {
            if agents.installedTools.isEmpty {
                PageNote(text: t("Claude Code sama Codex belum kepasang di Mac ini."))
                    .frame(height: 226)
            } else {
                HStack(spacing: 14) {
                    ForEach(agents.installedTools) { tool in
                        QuotaTank(model: model, tool: tool, quota: agents.quotas.first { $0.tool == tool })
                    }
                    sessions.frame(maxWidth: .infinity)
                }
                .frame(height: 226)
            }
        }
        .task {
            guard !isStill else { return }
            agents.lookAgain()
            await agents.refreshQuotas()
        }
    }

    @ViewBuilder
    private var sessions: some View {
        let sorted = agents.sessions.sorted { ($0.order, $1.since) < ($1.order, $0.since) }
        if sorted.isEmpty {
            VStack(spacing: 10) {
                SpriteView(sheet: model.sheet, state: .duduk, quota: model.facts.lowestQuota)
                Text(t("Belum ada yang jalan")).font(.awet(13, .medium)).foregroundStyle(Ink.text2)
            }
        } else if sorted.count <= 3 {
            VStack(alignment: .leading, spacing: SessionRow.gap) {
                ForEach(sorted) { SessionRow(model: model, session: $0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: SessionRow.gap) {
                    ForEach(sorted) { SessionRow(model: model, session: $0) }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension AgentSession {
    /// The one that waits for the user comes first, a finished one last.
    var order: Int {
        switch state {
        case .needsYou: 0
        case .working: 1
        case .done: 2
        }
    }
}

private struct SessionRow: View {
    let model: IslandModel
    let session: AgentSession
    static let gap: CGFloat = 14
    @State private var hovering = false

    var body: some View {
        ReachingButton(y: Self.gap / 2) {
            model.openAgent(session)
        } label: {
            HStack(spacing: 8) {
                SpriteView(sheet: model.sheet, state: sprite, quota: model.facts.quotas.first { $0.tool == session.tool }?.lowest)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.project).font(.awet(14, .semibold)).foregroundStyle(Ink.text)
                    HStack(spacing: 6) {
                        BrandMark(session.tool).view(14)
                        status.font(.awet(12, .medium)).foregroundStyle(session.state == .needsYou ? Ink.floatText : Ink.text2)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .background(RoundedRectangle(cornerRadius: 16).fill(hovering ? Ink.card : .clear).padding(.vertical, -3))
        }
        .onHover { hovering = $0 }
        .help(t("Buka %@", session.project))
    }

    private var sprite: SpriteState {
        switch session.state {
        case .working: .kerja
        case .needsYou: .butuh
        case .done: .selesai
        }
    }

    @ViewBuilder
    private var status: some View {
        switch session.state {
        case .working: Ticking(model: model, every: 60) { Text(Fmt.duration($0.timeIntervalSince(session.since))) }
        case .needsYou: Text(t("Butuh kamu"))
        case .done: Text(t("Selesai"))
        }
    }
}

/// What is left of the short window as water, the weekly window in the corner.
private struct QuotaTank: View {
    let model: IslandModel
    let tool: AgentTool
    let quota: AgentQuota?
    @State private var reading = false

    var body: some View {
        let left = quota?.shown?.remaining
        let low = (left ?? 1) <= Quota.low
        ZStack {
            Ink.tank
            number(left).foregroundStyle(Ink.text)
            age.foregroundStyle(Ink.text2)
            if let left {
                Filling(level: left) { level in
                    let front = WaterShape(level: level, wave: 4, top: 0.16)
                    ZStack {
                        WaterShape(level: level, wave: 5, flipped: true, top: 0.14).fill(low ? Ink.sandBack : Ink.waterBack)
                        front.fill(low ? Ink.float : Ink.water)
                        ZStack {
                            number(left)
                            age
                            reset
                        }
                        .foregroundStyle(Ink.onWater).mask(front.fill())
                    }
                }
                reset.foregroundStyle(Ink.text).mask { if left < 0.06 { Rectangle() } }
            } else {
                unread
            }
            corners
        }
        .frame(width: 170)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }

    private func number(_ left: Double?) -> some View {
        Text(left.map { "\(Int(($0 * 100).rounded()))" } ?? "")
            .font(.awet(66, .semibold)).tracking(-3)
            .contentTransition(.numericText())
            .offset(y: -6)
    }

    /// Claude Code renews its figure rarely, so an old one says how old it is.
    @ViewBuilder
    private var age: some View {
        if let quota, quota.age(at: model.now()) != nil {
            Ticking(model: model, every: 60) { Text(t("%@ lalu", Fmt.duration($0.timeIntervalSince(quota.readAt)))) }
                .font(.awet(12, .medium))
                .offset(y: 38)
        }
    }

    @ViewBuilder
    private var reset: some View {
        if let resets = quota?.shown?.resetsAt, resets > model.now() {
            VStack {
                Spacer()
                HStack(spacing: 7) {
                    // The week alone: the short window has started anew and has no figure yet.
                    Icon(quota?.session == nil ? .calendarDays : .clock, size: 18)
                    Ticking(model: model, every: 60) { Text(Fmt.duration(resets.timeIntervalSince($0))).font(.awet(16, .semibold)) }
                }
                .frame(height: 38)
            }
        }
    }

    private var corners: some View {
        VStack {
            HStack {
                BrandMark(tool).view(24)
                Spacer()
                if let weekly = quota?.weekly, quota?.session != nil {
                    HStack(spacing: 5) {
                        Icon(.calendarDays, size: 14).foregroundStyle(Ink.text2)
                        Text(Words.percent(weekly.remaining)).font(.awet(13, .semibold))
                            .foregroundStyle(weekly.remaining <= Quota.low ? Ink.floatText : Ink.text)
                    }
                    .help(t("Sisa kuota minggu ini"))
                }
            }
            .padding(14)
            Spacer()
        }
    }

    private var unread: some View {
        VStack(spacing: 10) {
            Text(t("Belum kebaca")).font(.awet(14, .semibold)).foregroundStyle(Ink.text)
            PillButton(title: reading ? t("Bentar...") : t("Coba lagi"), prominent: false) {
                guard !reading else { return }
                reading = true
                Task {
                    await model.services.agents.refreshQuotas(askingAgain: true)
                    reading = false
                }
            }
        }
    }

    private var label: String {
        guard let left = quota?.shown?.remaining else { return t("Kuota %@ belum kebaca", Words.short(tool)) }
        let text = t("Kuota %@ sisa %@", Words.short(tool), Words.percent(left))
        guard let age = quota?.age(at: model.now()) else { return text }
        return text + ", " + t("%@ lalu", Words.span(age))
    }
}
