import AwetCore
import AwetUI
import SwiftUI

/// One set of similar photos, three to a row. The starred one stays.
struct PhotoRows: View {
    let model: DuplicateModel
    let set: DuplicateSet
    let width: CGFloat
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let tile = min(220, ((width - 26) / 3).rounded(.down))
        let size = CGSize(width: tile, height: (tile * 126 / 138).rounded())
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: 13), count: 3), alignment: .leading, spacing: 13) {
            ForEach(Array(set.files.enumerated()), id: \.element) { index, url in
                photo(url, number: index + 1, size: size)
            }
        }
        .frame(width: width)
    }

    private func photo(_ url: URL, number: Int, size: CGSize) -> some View {
        let kept = url == set.keep
        let on = model.isOn(url, in: set)
        return PhotoTile(
            url: url, size: size, sample: (SampleArt.group(set.name), number - 1), kept: kept, on: on,
            label: kept ? t("%@ foto %lld, disimpan", set.name, number) : t("%@ foto %lld", set.name, number),
            toggle: { model.toggle(url, in: set) }, keep: { model.keep(url, in: set) }
        )
        .contextMenu {
            if !kept { Button(t("Simpan yang ini")) { model.keep(url, in: set) } }
            Button(t("Tampilkan di Finder")) { services.spaceMap.reveal(url) }
        }
    }
}

private struct PhotoTile: View {
    let url: URL
    let size: CGSize
    let sample: (Int, Int)
    let kept: Bool
    let on: Bool
    let label: String
    let toggle: () -> Void
    let keep: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: toggle) {
                PhotoThumbnail(url: url, size: size, sample: sample)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .circular))
            }
            .buttonStyle(AwetPress(radius: 14))
            .tip(label, url.path)
            .accessibilityValue(kept ? t("Disimpan") : on ? t("Dicentang") : t("Nggak dicentang"))
            .accessibilityAction(named: t("Simpan yang ini"), keep)
            Group {
                if kept {
                    Icon(.star, size: 11, color: .onWater)
                        .frame(width: 18, height: 18)
                        .background(Color.float, in: Circle())
                        .tip(t("Yang ini tetap disimpan"))
                } else {
                    Tick(isOn: on, label: t("Buang %@", label), outline: .onWater) { _ in toggle() }
                }
            }
            .padding(9)
        }
        .overlay(alignment: .bottomTrailing) {
            if hovering && !kept {
                RoundButton(.star, label: t("Jadiin yang disimpan"), size: 26, action: keep).padding(8)
            }
        }
        .frame(width: size.width, height: size.height)
        .onHover { hovering = $0 }
    }
}
