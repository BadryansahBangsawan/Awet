import AwetCore
import AwetUI
import SwiftUI

struct CapturePage: View {
    let model: IslandModel
    private var capture: CaptureModel { model.models.capture }

    var body: some View {
        HStack(spacing: 20) {
            VStack(spacing: 8) {
                ForEach(Array(CaptureKind.allCases.enumerated()), id: \.element) { index, kind in button(kind, index) }
            }
            .frame(width: 132)
            latest.frame(maxWidth: .infinity)
        }
        .frame(height: 174)
        .onAppear(perform: listen)
        .onChange(of: items.map(\.id)) { listen() }
    }

    private var items: [CaptureItem] { if case .items(let items) = capture.scan { items } else { [] } }

    private func listen() {
        let model = model, items = items, kinds = CaptureKind.allCases
        model.keys.select(count: kinds.count + items.count) { index in
            if index < kinds.count { model.take(kinds[index]) } else { NSWorkspace.shared.open(items[index - kinds.count].url) }
        }
    }

    @ViewBuilder
    private var latest: some View {
        if capture.needsPermission {
            PageNote(text: t("Awet butuh izin Perekaman Layar. Habis dinyalain, buka ulang Awet."), button: t("Buka Setelan")) {
                PrivacySettings.open("ScreenCapture")
            }
        } else if capture.hasFailed {
            PageNote(text: t("Layarnya nggak kefoto. Cek folder tempat nyimpannya."))
        } else {
            switch capture.scan {
            case nil: PageNote(text: t("Lagi buka tangkapan..."))
            case .denied:
                PageNote(text: t("Izin folder tangkapan dimatikan. Nyalain di Setelan, bagian File & Folder."), button: t("Buka Setelan")) {
                    PrivacySettings.open("FilesAndFolders")
                }
            case .missing: PageNote(text: t("Folder tangkapannya nggak ketemu."), button: t("Coba lagi")) { capture.look() }
            case .items(let items):
                if items.isEmpty { EmptyObject(.scan, t("Belum ada tangkapan")) } else {
                    PageList(model: model, items: items, takesKeys: false, firstKey: CaptureKind.allCases.count, open: { _ in }) { row($0) }
                }
            }
        }
    }

    private func row(_ item: CaptureItem) -> some View {
        PageRow(
            title: item.url.deletingPathExtension().lastPathComponent, fact: when(item.date), tip: t("Buka gambar"), dragged: item.url,
            markWidth: 34, action: { NSWorkspace.shared.open(item.url) }
        ) {
            Group {
                if let picture = item.picture { Image(decorative: picture, scale: 2).resizable().scaledToFill() } else { Icon(.image, size: 18) }
            }
            .frame(width: 34, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } extra: {
            IconButton(icon: .folderOpen, tip: t("Tunjukin %@ di Finder", item.url.lastPathComponent), size: 32) {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private func when(_ date: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: model.now()) { return Fmt.clock(date) }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
    }

    private func button(_ kind: CaptureKind, _ index: Int) -> some View {
        Button { model.take(kind) } label: {
            HStack(spacing: 10) {
                Icon(icon(kind), size: 20)
                Text(name(kind)).font(.awet(14, .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Ink.text)
            .padding(.horizontal, 14).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Ink.tank))
            .overlay {
                if model.keys.index == index { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.water, lineWidth: 2) }
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(t("Tangkap %@", name(kind)))
    }

    private func icon(_ kind: CaptureKind) -> IconName {
        switch kind {
        case .area: .scan
        case .window: .appWindow
        case .screen: .monitor
        }
    }

    private func name(_ kind: CaptureKind) -> String {
        switch kind {
        case .area: t("Area")
        case .window: t("Jendela")
        case .screen: t("Layar")
        }
    }
}
