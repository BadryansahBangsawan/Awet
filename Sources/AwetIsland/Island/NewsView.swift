import AwetCore
import AwetUI
import SwiftUI

struct NewsView: View {
    let model: IslandModel
    let news: News
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                let active = model.facts.working.count + model.facts.waiting.count
                if active > 0 {
                    Text("\(active)")
                    Text(t("agent")).fontWeight(.medium).foregroundStyle(Ink.text2)
                }
                Spacer()
                if let quota = model.facts.shownQuota, let left = quota.shown?.remaining {
                    if active > 0 { BrandMark(quota.tool).view(15) }
                    Text(Words.percent(left))
                }
            }
            .font(.awet(13, .semibold))
            .padding(.horizontal, 14)
            .frame(height: model.notch.notch.height)
            HStack(spacing: 14) {
                mark.frame(width: 58, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(news.title).font(.awet(17, .semibold)).lineLimit(1)
                    detail.font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(1)
                }
                Spacer(minLength: 0)
                action
            }
            .padding(.horizontal, 20)
            .frame(height: 74)
        }
        .foregroundStyle(Ink.text)
        .contentShape(Rectangle())
        .onTapGesture { model.follow(news) }
        .accessibilityElement(children: .contain)
        .onAppear { Announcer.say(news.title) }
    }

    @ViewBuilder
    private var mark: some View {
        switch news {
        case .cutoffFailed: IslandVessel(.batteryMedium, size: 54, level: (model.services.battery.status?.reading.level ?? 90) / 100, color: Ink.float)
        case .timerDone: IslandVessel(.timer, size: 54, level: 1)
        case .watched(let news): IslandVessel(.eye, size: 54, level: 0.7, color: news.kind == .down ? Ink.float : Ink.water)
        case .needsYou: SpriteView(sheet: model.sheet, state: .butuh, quota: model.facts.lowestQuota)
        case .finished: SpriteView(sheet: model.sheet, state: .selesai, quota: model.facts.lowestQuota)
        case .quotaLow: SpriteView(sheet: model.sheet, state: .tipis, quota: model.facts.lowestQuota)
        }
    }

    @ViewBuilder
    private var detail: some View {
        HStack(spacing: 6) {
            switch news {
            case .needsYou(let s):
                BrandMark(s.tool).view(14)
                Ticking(model: model, every: 60) { Text(Fmt.duration($0.timeIntervalSince(s.since))) }
            case .finished(let s, let worked):
                BrandMark(s.tool).view(14)
                Text(s.project)
                Text(Fmt.duration(worked))
            case .quotaLow(_, _, let resets):
                if let resets, resets > model.now() {
                    Icon(.clock, size: 14)
                    Text(t("Keisi lagi %@", Fmt.duration(resets.timeIntervalSince(model.now()))))
                }
            case .cutoffFailed:
                Text(t("Harusnya berhenti di %d%%", model.services.battery.status?.effectiveLimit ?? 80))
            case .timerDone(let minutes):
                Text(t("%d menit", minutes))
            case .watched(let news):
                Text(news.name).truncationMode(.middle)
            }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch news {
        case .needsYou(let s), .finished(let s, _):
            IconButton(icon: .arrowUpRight, tip: t("Buka agent"), prominent: true) {
                model.services.agents.open(s)
                model.dismissNews()
            }
        case .cutoffFailed:
            IconButton(icon: .rotateCcw, tip: t("Coba lagi"), prominent: true) {
                guard !retrying else { return }
                retrying = true
                Task {
                    await model.services.battery.retryCutoff()
                    retrying = false
                }
            }
            .opacity(retrying ? 0.5 : 1)
        case .quotaLow, .timerDone, .watched:
            IconButton(icon: .x, tip: t("Tutup"), prominent: true) { model.dismissNews() }
        }
    }
}

extension News {
    var title: String {
        switch self {
        case .needsYou(let s): t("%@ butuh kamu", s.project)
        case .cutoffFailed: t("Masih ngecas")
        case .finished: t("Selesai")
        case .quotaLow(let tool, let left, _): t("Kuota %@ tinggal %@", Words.short(tool), Words.percent(left))
        case .timerDone: t("Timer selesai")
        case .watched(let news):
            switch news.kind {
            case .changed: t("Foldernya berubah")
            case .down: t("Webnya mati")
            case .up: t("Webnya nyala lagi")
            case .ended: t("Prosesnya selesai")
            }
        }
    }
}
