import AppKit
import AwetCore
import AwetUI
import SwiftUI
import UniformTypeIdentifiers

struct DownloadsPage: View {
    let model: IslandModel
    private var downloads: DownloadsModel { model.models.downloads }

    var body: some View {
        Group {
            switch downloads.scan {
            case nil: PageNote(text: t("Lagi buka folder Unduhan..."))
            case .denied:
                PageNote(text: t("Izin folder Unduhan dimatikan. Nyalain di Setelan, bagian File & Folder."), button: t("Buka Setelan")) {
                    downloads.openPrivacySettings()
                }
            case .missing: PageNote(text: t("Folder Unduhan nggak kebuka."), button: t("Coba lagi")) { downloads.look() }
            case .items(let items):
                if items.isEmpty { empty } else {
                    HStack(spacing: 20) {
                        hero(items)
                        PageList(model: model, items: items, open: downloads.open) { row($0) }
                    }
                }
            }
        }
        .frame(height: 174)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            IslandVessel(.arrowDownToLine, size: 74, level: 0)
            Text(t("Folder Unduhan kosong")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
        }
        .frame(maxWidth: .infinity)
    }

    /// The speed while something comes in, otherwise how much came in today.
    private func hero(_ items: [DownloadItem]) -> some View {
        let running = items.filter(\.isRunning), now = model.now()
        let today = items.filter { !$0.isRunning && Calendar.current.isDate($0.added, inSameDayAs: now) }.count
        let known = running.compactMap(\.share)
        return PageHero(
            value: running.isEmpty ? (today == DownloadFolder.most ? "\(today)+" : "\(today)") : t("%@/dtk", Fmt.bytes(Int64(downloads.meter.total))),
            detail: running.isEmpty ? t("hari ini") : nil
        ) {
            IslandVessel(
                .arrowDownToLine, size: 74, level: running.isEmpty ? 0 : known.isEmpty ? 0.5 : known.reduce(0, +) / Double(known.count))
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        PageRow(
            title: item.name, detail: detail(item), fact: fact(item), tip: item.isRunning ? t("Tunjukin di Finder") : t("Buka file"),
            dragged: item.isRunning ? nil : item.url, action: { downloads.open(item) }
        ) {
            Image(nsImage: Self.icon(item)).resizable().accessibilityHidden(true)
        } extra: {
            IconButton(icon: .folderOpen, tip: t("Tunjukin %@ di Finder", item.name), size: 32) { downloads.reveal(item) }
        }
    }

    private func detail(_ item: DownloadItem) -> String? {
        guard item.isRunning else { return nil }
        let speed = downloads.meter.speed(item)
        return speed > 0 ? t("%@/dtk", Fmt.bytes(Int64(speed))) : t("Nunggu data")
    }

    private func fact(_ item: DownloadItem) -> String? { item.share.map(Words.percent) ?? item.bytes.map(Fmt.bytes) }

    /// The icon of its kind. The file itself is not opened for it.
    private static func icon(_ item: DownloadItem) -> NSImage {
        let kind = item.bytes == nil && item.url.pathExtension.isEmpty
            ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension)
        return NSWorkspace.shared.icon(for: kind ?? .data)
    }
}
