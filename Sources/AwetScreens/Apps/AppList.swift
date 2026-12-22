import AwetCore
import AwetUI
import SwiftUI

/// The card on the left: search, order and a two-column grid of apps.
struct AppList: View {
    @Bindable var model: AppsModel
    @Namespace private var space
    @FocusState private var gridFocused: Bool
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        VStack(spacing: 4) {
            search
            if model.visible.isEmpty {
                empty
            } else {
                grid
            }
        }
        .padding(6)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }

    private var search: some View {
        HStack(spacing: 8) {
            Icon(.search, size: 16, color: .ink2)
            TextField("", text: $model.query)
                .textFieldStyle(.plain)
                .font(.body13)
                .foregroundStyle(Color.ink)
                .tint(.float)
                .accessibilityLabel(t("Cari app"))
                .onExitCommand { model.query = "" }
                .onSubmit { if let app = model.selected { model.selectedID = app.id } }
            if !model.query.isEmpty {
                RoundButton(.x, label: t("Hapus tulisan"), size: 22, look: .bare) { model.query = "" }
            }
            Button {
                model.cycleSort()
            } label: {
                Icon(sortIcon, size: 16, color: .ink2).frame(width: 24, height: 24)
            }
            .buttonStyle(AwetPress(radius: 8, hoverScale: 1.12))
            .tip(sortTitle, t("Klik buat ganti urutan"))
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(height: 34)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 11, style: .circular))
    }

    private var sortIcon: IconName {
        switch model.sort {
        case .size: .arrowDownWideNarrow
        case .name: .penLine
        case .unused: .clock
        }
    }

    private var sortTitle: String {
        switch model.sort {
        case .size: t("Urut: paling gede")
        case .name: t("Urut: nama")
        case .unused: t("Urut: lama nggak dibuka")
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text(t("Nggak ketemu \u{201C}%@\u{201D}", model.query)).font(.note).foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center).lineLimit(3)
            PillButton(t("Hapus pencarian"), look: .inset, height: 34) { model.query = "" }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        let selected = model.selected?.id
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: [GridItem(.fixed(108), spacing: 4), GridItem(.fixed(108), spacing: 4)], spacing: 4) {
                    ForEach(model.visible) { app in cell(app, on: app.id == selected).id(app.id) }
                }
                .motion(Motion.slide, value: selected)
                .motion(Motion.card, value: model.visible.map(\.id))
            }
            .scrollIndicators(.never)
            // The focus sits behind the grid: on the scroll view itself every cell would count as focused too.
            .background {
                Color.clear.focusable().focused($gridFocused).focusEffectDisabled()
                    .accessibilityLabel(t("Daftar app, pilih pakai panah"))
            }
            .overlay { FocusRing(visible: gridFocused, radius: 13) }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                let step = press.key == .upArrow ? -2 : press.key == .downArrow ? 2 : press.key == .leftArrow ? -1 : 1
                model.moveSelection(by: step)
                if let id = model.selectedID { scroll.scrollTo(id) }
                return .handled
            }
            .onKeyPress(.return) {
                guard let app = model.selected, !app.isProtected else { return .ignored }
                model.openUninstall(app)
                return .handled
            }
        }
    }

    private func cell(_ app: AppInfo, on: Bool) -> some View {
        let size = app.totalBytes.map(AppsText.bytes)
        return Button {
            model.selectedID = app.id
        } label: {
            VStack(spacing: 7) {
                AppIcon(bundleID: app.bundleID, url: app.url, size: 42)
                if let size {
                    Text(size).font(.awet(12, on ? .bold : .medium)).foregroundStyle(on ? Color.ink : .ink2)
                } else {
                    Spinner(size: 13).frame(height: 15)
                }
            }
            .frame(width: 108, height: 91)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 13, style: .circular).fill(Color.inset)
                        .matchedGeometryEffect(id: "chosen", in: space, isSource: !isStill)
                }
            }
        }
        .buttonStyle(AwetPress(radius: 13))
        .tip(app.name, size ?? t("Lagi diukur"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
