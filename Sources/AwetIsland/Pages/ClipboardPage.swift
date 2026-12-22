import AwetCore
import AwetUI
import SwiftUI

struct ClipboardPage: View {
    let model: IslandModel
    private var clipboard: ClipboardModel { model.models.clipboard }

    var body: some View {
        Group {
            if clipboard.isDenied {
                PageNote(text: t("Izin baca salinan dimatikan. Nyalain di Setelan, bagian Tempel dari App Lain."), button: t("Buka Setelan")) {
                    PrivacySettings.open("Pasteboard")
                }
            } else if clipboard.clips.isEmpty {
                EmptyObject(.clipboard, t("Salin sesuatu, nanti muncul di sini"))
            } else {
                HStack(spacing: 20) {
                    PageHero(value: "\(clipboard.clips.count)", detail: t("salinan")) {
                        IslandVessel(.clipboard, size: 74, level: Double(clipboard.clips.count) / Double(ClipboardModel.most))
                    }
                    PageList(model: model, items: clipboard.clips, open: clipboard.copy) { ClipRow(clip: $0, clipboard: clipboard) }
                    IconButton(icon: .trash2, tip: t("Lupain semua salinan"), size: 38) {
                        withAnimation(Motion.settle) { clipboard.clear() }
                    }
                }
            }
        }
        .frame(height: 174)
    }
}

private struct ClipRow: View {
    let clip: Clip
    let clipboard: ClipboardModel
    @State private var picture: CGImage?
    @Environment(\.isStill) private var isStill

    var body: some View {
        let done = clipboard.copied == clip.id
        PageRow(title: title, detail: detail, fact: done ? nil : Fmt.clock(clip.date), tip: t("Salin lagi"), cut: .tail, action: { clipboard.copy(clip) }) {
            mark
        } extra: {
            if done { Icon(.check, size: 18).foregroundStyle(Ink.water).frame(width: 40).accessibilityLabel(t("Kesalin")) }
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch clip.content {
        case .text: Icon(.fileText, size: 18).foregroundStyle(Ink.text2)
        case .link: Icon(.link, size: 18).foregroundStyle(Ink.text2)
        case .files(let urls): Image(nsImage: FileKind.icon(urls.first)).resizable().accessibilityHidden(true)
        case .picture(let data, _):
            let shown = picture ?? (isStill ? Thumbnail.of(data) : nil)
            Group {
                if let shown { Image(decorative: shown, scale: 2).resizable().scaledToFill() } else { Icon(.image, size: 18).foregroundStyle(Ink.text2) }
            }
            .frame(width: 24, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .task { picture = await Task.detached { Thumbnail.of(data) }.value }
        }
    }

    private var title: String {
        switch clip.content {
        case .text(let text):
            String(text.prefix(300)).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        case .link(let url): (url.host() ?? "") + (url.path() == "/" ? "" : url.path())
        case .files(let urls): urls.first?.lastPathComponent ?? ""
        case .picture: t("Gambar")
        }
    }

    private var detail: String? {
        switch clip.content {
        case .text(let text):
            let lines = text.prefix(20_000).split(whereSeparator: \.isNewline).count
            return lines > 1 ? t("%d baris", lines) : nil
        case .link: return nil
        case .files(let urls): return urls.count > 1 ? t("dan %d file lagi", urls.count - 1) : nil
        case .picture(let data, _): return Thumbnail.size(data).map { "\($0.width) x \($0.height)" }
        }
    }
}
