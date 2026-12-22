import AwetCore
import AwetUI
import SwiftUI

/// Awet's own news and the agents' news of today. macOS has no public way to read what other apps announce.
struct NotificationsPage: View {
    let model: IslandModel

    var body: some View {
        Ticking(model: model, every: 60) { now in
            let entries = model.log.today(now)
            if entries.isEmpty {
                VStack(spacing: 14) {
                    IslandVessel(.bell, size: 74, level: 0)
                    Text(t("Belum ada kabar hari ini")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .center, spacing: 20) {
                    PageHero(value: "\(entries.count)", detail: t("kabar")) {
                        IslandVessel(.bell, size: 74, level: min(1, Double(entries.count) / 8))
                    }
                    PageList(model: model, items: entries, open: { model.openEntry($0.news) }) { row($0, now) }
                    IconButton(icon: .checkCheck, tip: t("Hapus semua kabar"), size: 38) {
                        withAnimation(Motion.settle) { model.log.clear() }
                    }
                }
            }
        }
        .frame(height: 174)
    }

    private func row(_ entry: NewsLog.Entry, _ now: Date) -> some View {
        PageRow(
            title: entry.news.title, detail: detail(entry.news), fact: Fmt.clock(entry.date), tip: tip(entry.news),
            action: { model.openEntry(entry.news) }
        ) {
            switch entry.news {
            case .needsYou(let s), .finished(let s, _): BrandMark(s.tool).view(20)
            case .quotaLow(let tool, _, _): BrandMark(tool).view(20)
            case .cutoffFailed: Icon(.batteryWarning, size: 20).foregroundStyle(Ink.float)
            case .timerDone: Icon(.timer, size: 20).foregroundStyle(Ink.text)
            }
        }
    }

    private func detail(_ news: News) -> String? {
        switch news {
        case .finished(let s, let worked): "\(s.project) · \(Fmt.duration(worked))"
        case .timerDone(let minutes): t("%d menit", minutes)
        case .cutoffFailed, .needsYou, .quotaLow: nil
        }
    }

    private func tip(_ news: News) -> String {
        switch news {
        case .needsYou, .finished: t("Buka agent")
        case .cutoffFailed: t("Buka Baterai")
        case .quotaLow: t("Lihat kuota")
        case .timerDone: t("Buka Timer")
        }
    }
}
