import AwetCore
import AwetUI
import SwiftUI
import UniformTypeIdentifiers

/// Dilewati: paths that scanning and cleaning never touch.
struct ExclusionsPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var model = SettingsModel()
    @State private var picks = false
    @State private var isTargeted = false

    var body: some View {
        let paths: [String] = services.cleanup.excludedPaths
        Group {
            if paths.isEmpty {
                StateMessage(
                    .folderX, level: 0, title: t("Belum ada yang dilewati"), detail: t("Tarik folder ke sini, atau pilih sendiri"),
                    button: t("Pilih folder"), icon: .plus
                ) { picks = true }
            } else {
                list(paths)
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular)
                .strokeBorder(Color.waterBack, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .opacity(isTargeted ? 1 : 0)
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.exclude(urls, services.cleanup)
            return !urls.isEmpty
        } isTargeted: { isTargeted = $0 }
        .fileImporter(isPresented: $picks, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.exclude(urls, services.cleanup)
            case .failure: model.notice = Notice(text: t("Foldernya nggak bisa dibuka"))
            }
        }
        .notice($model.notice) { model.undoInclude(services.cleanup) }
        .roomHeader { BackHeader(title: t("Dilewati")) }
    }

    private func list(_ paths: [String]) -> some View {
        VStack(spacing: 12) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(paths, id: \.self) { path in row(path, isLast: path == paths.last) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
            }
            PillButton(t("Pilih folder"), icon: .plus, width: 220, height: 46) { picks = true }
        }
    }

    private func row(_ path: String, isLast: Bool) -> some View {
        let shown = SettingsModel.short(path)
        return HStack(spacing: 12) {
            Icon(.folderX, size: 18, color: .ink2)
            Text(shown).font(.body13).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle).help(shown)
            Spacer(minLength: 8)
            RoundButton(.x, label: t("Jangan lewati %@ lagi", shown), size: 28, look: .inset) {
                model.include(path, services.cleanup)
            }
        }
        .frame(height: 44)
        .overlay(alignment: .bottom) { if !isLast { Color.hairline.frame(height: 1) } }
    }
}
