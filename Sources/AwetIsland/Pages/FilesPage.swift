import AwetCore
import AwetUI
import SwiftUI

struct FilesPage: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill
    private var shelf: ShelfModel { model.models.shelf }

    var body: some View {
        Group {
            if shelf.files.isEmpty {
                if shelf.isLoaded { EmptyObject(.folder, t("Taruh file di sini, tarik lagi kalau perlu")) } else { PageNote(text: t("Lagi buka rak...")) }
            } else {
                HStack(spacing: 20) {
                    hero
                    PageList(model: model, items: shelf.files, open: shelf.open) { row($0) }
                    IconButton(icon: .checkCheck, tip: t("Kosongin rak, filenya tetap ada"), size: 38) {
                        withAnimation(Motion.settle) { shelf.clear() }
                    }
                }
            }
        }
        .frame(height: 174)
        .overlay {
            if shelf.isInviting {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Ink.water, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 7]))
                    .padding(.vertical, -4)
            }
        }
        .animation(Motion.settle, value: shelf.isInviting)
    }

    /// The object holds them all: dragging it takes every file along.
    private var hero: some View {
        PageHero(value: "\(shelf.files.count)", detail: t("file")) {
            IslandVessel(.folder, size: 74, level: min(1, Double(shelf.files.count) / 8))
        }
        .overlay { if !isStill { FileDrag(files: shelf.usable, tip: t("Tarik buat bawa semuanya")) } }
    }

    private func row(_ file: ShelfFile) -> some View {
        PageRow(
            title: file.url.lastPathComponent, detail: file.isMissing ? t("Udah nggak ada di tempatnya") : nil,
            tip: file.isMissing ? t("Filenya nggak ketemu") : t("Buka file"), dragged: file.isMissing ? nil : file.url,
            action: { shelf.open(file) }
        ) {
            Image(nsImage: FileKind.icon(file.url, isFolder: file.isFolder)).resizable().accessibilityHidden(true)
        } extra: {
            IconButton(icon: .x, tip: t("Turunin %@ dari rak", file.url.lastPathComponent), size: 32) {
                withAnimation(Motion.settle) { shelf.remove(file) }
            }
        }
        .opacity(file.isMissing ? 0.55 : 1)
    }
}
