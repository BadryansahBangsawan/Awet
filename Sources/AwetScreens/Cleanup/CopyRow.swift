import AwetCore
import AwetUI
import SwiftUI

/// One set of identical files: the name, then every copy on one shelf.
struct CopyRow: View {
    let model: DuplicateModel
    let set: DuplicateSet
    let width: CGFloat
    @Environment(\.services) private var services: AppServices

    private var kind: VesselKind {
        switch URL(fileURLWithPath: set.name).pathExtension.lowercased() {
        case "mov", "mp4", "m4v", "mkv", "avi": .fileVideo
        case "xip", "dmg", "iso", "pkg": .disc3
        case "zip", "gz", "tar", "rar", "7z": .fileArchive
        case "jpg", "jpeg", "png", "heic", "gif", "tiff", "raw": .image
        case "mp3", "m4a", "wav", "flac", "aac": .music
        default: .fileText
        }
    }

    var body: some View {
        let shelf = width - 126
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(set.name).font(.awet(14)).foregroundStyle(Color.ink).lineLimit(2).truncationMode(.middle)
                Text(Fmt.bytes(set.bytesEach)).font(.note).foregroundStyle(Color.ink2)
            }
            .frame(width: 118, alignment: .leading)
            .offset(y: 42)
            .accessibilityElement(children: .combine)
            Shelf().frame(width: shelf).offset(x: 126, y: 104)
            ScrollView(.horizontal, showsIndicators: set.files.count > 3) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(set.files.enumerated()), id: \.element) { index, url in copy(url, number: index + 1) }
                }
                .frame(minWidth: shelf)
            }
            .frame(width: shelf, height: 100)
            .offset(x: 126, y: 7)
        }
        .frame(width: width, height: 120, alignment: .topLeading)
    }

    private func copy(_ url: URL, number: Int) -> some View {
        let kept = url == set.keep
        let on = model.isOn(url, in: set)
        return CopyObject(
            kind: kind, level: FillLevel.copy(set.bytesEach), color: kept || !on ? .water : .sand2, kept: kept, on: on,
            label: kept ? t("%@ salinan %lld, disimpan", set.name, number) : t("%@ salinan %lld", set.name, number),
            path: url.path, toggle: { model.toggle(url, in: set) }, keep: { model.keep(url, in: set) }
        )
        .contextMenu {
            if !kept { Button(t("Simpan yang ini")) { model.keep(url, in: set) } }
            Button(t("Tampilkan di Finder")) { services.spaceMap.reveal(url) }
        }
    }
}

private struct CopyObject: View {
    let kind: VesselKind
    let level: Double
    let color: Color
    let kept: Bool
    let on: Bool
    let label: String
    let path: String
    let toggle: () -> Void
    let keep: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button(action: toggle) { Vessel(kind, size: 94, level: level, color: color).frame(width: 92, height: 94) }
                .buttonStyle(AwetPress(radius: 12))
                .tip(label, path)
                .accessibilityValue(kept ? t("Dikunci") : on ? t("Dicentang") : t("Nggak dicentang"))
                .accessibilityAction(named: t("Simpan yang ini"), keep)
            Group {
                if kept {
                    Icon(.lock, size: 11, color: .canvas)
                        .frame(width: 20, height: 20)
                        .background(Color.ink, in: Circle())
                        .tip(t("Yang ini tetap disimpan"))
                } else {
                    Tick(isOn: on, label: t("Buang %@", label)) { _ in toggle() }
                }
            }
            .offset(x: 74)
            if hovering && !kept {
                RoundButton(.lock, label: t("Simpan yang ini"), size: 24, action: keep).offset(x: 70, y: 68)
            }
        }
        .frame(width: 92, height: 94)
        .onHover { hovering = $0 }
    }
}
