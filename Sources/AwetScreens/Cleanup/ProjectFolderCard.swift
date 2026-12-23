import AwetCore
import AwetUI
import SwiftUI
import UniformTypeIdentifiers

/// The folders projects are in: the card that lists them, and the panel to add one.
struct ProjectFolderDialogs: ViewModifier {
    @Bindable var model: CleanModel
    @Environment(\.services) private var services: AppServices

    func body(content: Content) -> some View {
        content
            .modalCard(isPresented: $model.showsFolders, width: 360) {
                ProjectFolderCard(folders: services.cleanup.projectFolders) { path in
                    services.cleanup.removeProjectFolder(path)
                } add: {
                    model.picksFolder = true
                } close: {
                    model.showsFolders = false
                }
            }
            .fileImporter(isPresented: $model.picksFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): model.addFolders(urls, services.cleanup)
                case .failure: model.notice = Notice(text: t("Foldernya nggak bisa dibuka"))
                }
            }
            .notice($model.notice)
    }
}

struct ProjectFolderCard: View {
    let folders: [ProjectFolder]
    let remove: (String) -> Void
    let add: () -> Void
    let close: () -> Void

    private static let rowHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Icon(.folderCode, size: 22)
                Text(t("Folder proyek")).font(.cardTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(folders) { row($0, isLast: $0.id == folders.last?.id) }
                }
            }
            .frame(height: Self.rowHeight * CGFloat(min(5, max(1, folders.count))))
            HStack(spacing: 8) {
                PillButton(t("Tambah"), icon: .plus, look: .inset, width: .infinity, height: 38, action: add)
                PillButton(t("Selesai"), icon: .check, width: .infinity, height: 38, action: close)
            }
        }
        .foregroundStyle(Color.ink)
    }

    private func row(_ folder: ProjectFolder, isLast: Bool) -> some View {
        let shown = SettingsModel.short(folder.path)
        return HStack(spacing: 12) {
            Icon(folder.isReachable ? .folder : .unplug, size: 18, color: folder.isReachable ? .ink2 : .floatText)
            VStack(alignment: .leading, spacing: 1) {
                Text(shown).font(.body13).lineLimit(1).truncationMode(.middle).help(shown)
                if !folder.isReachable {
                    Text(t("Nggak kebaca, disknya dicabut?")).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            RoundButton(.x, label: t("Jangan cari di %@ lagi", shown), size: 28, look: .inset) { remove(folder.path) }
        }
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) { if !isLast { Color.hairline.frame(height: 1) } }
    }
}
