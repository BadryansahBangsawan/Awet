import AwetCore
import AwetUI
import SwiftUI

struct NewsView: View {
    let model: IslandModel
    let news: News
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let tool = model.facts.usedTool { UsageRow(facts: model.facts, tool: tool) } else { Color.clear }
            }
            .font(.awet(13, .semibold))
            .padding(.horizontal, 14)
            .frame(height: model.notch.notch.height)
            HStack(spacing: 14) {
                mark.frame(width: 58, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(news.title).font(.awet(17, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    detail.font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(detailLines)
                }
                Spacer(minLength: 0)
                action
            }
            .padding(.horizontal, 20)
            .frame(height: 74)
        }
        .foregroundStyle(Ink.text)
        .contentShape(Rectangle())
        .onClick { model.follow(news) }
        .accessibilityElement(children: .contain)
        // The Mac and the player speak for themselves.
        .onAppear { if !news.isGlance { Announcer.say(news.title) } }
    }

    private var detailLines: Int {
        switch news {
        case .ssd, .offer, .cooler: 2
        default: 1
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch news {
        case .cutoffFailed: IslandVessel(.batteryMedium, size: 54, level: (model.services.battery.status?.reading.level ?? 90) / 100, color: Ink.float)
        case .tapClosed(let percent): IslandVessel(.batteryMedium, size: 54, level: Double(percent) / 100, color: Ink.float)
        case .timerDone: IslandVessel(.timer, size: 54, level: 1)
        case .watched(let news): IslandVessel(.eye, size: 54, level: 0.7, color: news.kind == .down ? Ink.float : Ink.water)
        case .ssd(let notice): IslandVessel(.hardDrive, size: 54, level: 0.7, color: notice.kind.isTrouble ? Ink.float : Ink.water)
        case .ejected: IslandVessel(.hardDrive, size: 54, level: 0)
        case .offer(_, let symbol):
            Circle().fill(Ink.tank).frame(width: 54, height: 54).overlay { SetupGlyph(symbol: symbol, color: Ink.text) }
        case .song: IslandVessel(.music, size: 54, level: 0.6)
        case .cooler(let news):
            Icon(news.icon, size: 30).foregroundStyle(news.isTrouble ? Ink.float : Ink.water)
        case .volume(let share): IslandVessel(.volume2, size: 54, level: share)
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
            case .tapClosed(let percent):
                Text(t("%d%%, nggak diisi walau dicolok", percent))
            case .timerDone(let minutes):
                Text(t("%d menit", minutes))
            case .watched(let news):
                Text(news.name).truncationMode(.middle)
            case .ssd(let notice):
                Text(notice.body)
            case .cooler(let news):
                if let detail = news.detail { Text(detail) }
            case .ejected:
                EmptyView()
            case .offer(let offer, _):
                Text(offer.text)
            case .song(let track):
                Text(track.artist)
            case .volume(let share):
                Capsule().fill(Ink.empty).frame(width: 220, height: 8)
                    .overlay(alignment: .leading) { Capsule().fill(Ink.water).frame(width: 220 * share) }
                    .motion(Motion.settle, value: share)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch news {
        case .needsYou(let s), .finished(let s, _):
            IconButton(icon: .arrowUpRight, tip: t("Buka agent"), prominent: true) {
                model.openAgent(s)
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
        case .tapClosed:
            IconButton(icon: .zap, tip: t("Buka keran baterai"), prominent: true) {
                model.dismissNews()
                Task { await model.services.battery.setMode(.normal) }
            }
        case .quotaLow, .timerDone, .watched:
            IconButton(icon: .x, tip: t("Tutup"), prominent: true) { model.dismissNews() }
        case .song: IconButton(icon: .skipForward, tip: t("Lagu berikutnya"), prominent: true) { model.music.send(.next) }
        case .volume: EmptyView()
        case .ssd, .ejected:
            IconButton(icon: .arrowUpRight, tip: t("Buka SSD"), prominent: true) { model.follow(news) }
        case .cooler:
            IconButton(icon: .arrowUpRight, tip: t("Buka Alat"), prominent: true) { model.follow(news) }
        case .offer(let offer, _):
            let closes = offer.closesOthers
            HStack(spacing: 6) {
                PillButton(title: closes ? t("Biarin") : t("Nanti"), prominent: false) { model.answerOffer(offer, false) }
                PillButton(title: closes ? t("Tutup") : t("Buka")) { model.answerOffer(offer, true) }
            }
        }
    }
}

extension StorageNotice.Kind {
    var isTrouble: Bool {
        switch self {
        case .lowSpace, .remountFailed, .budget: true
        case .unusualWriting, .keptMounted: false
        }
    }
}

extension News {
    var title: String {
        switch self {
        case .needsYou(let s): t("%@ butuh kamu", s.project)
        case .cutoffFailed: t("Masih ngecas")
        case .tapClosed: t("Keran baterai ketutup")
        case .finished: t("Selesai")
        case .quotaLow(let tool, let left, _): t("Kuota %@ tinggal %@", Words.short(tool), Words.percent(left))
        case .timerDone: t("Timer selesai")
        case .ssd(let notice): notice.title
        case .ejected(_, let name): t("%@ aman dicabut", name)
        case .offer(let offer, _): offer.name
        case .song(let track): track.title
        case .cooler(let news): news.title
        case .volume(let share): share > 0 ? Words.percent(share) : t("Senyap")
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
