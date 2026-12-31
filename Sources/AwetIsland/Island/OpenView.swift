import AwetCore
import AwetUI
import SwiftUI

struct OpenView: View {
    let model: IslandModel
    let tab: IslandTab
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            TabRow(model: model, tab: tab)
            ZStack(alignment: .top) {
                page.id(tab).transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .animation(isStill ? nil : Motion.page, value: tab)
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .page(.agent): AgentPage(model: model)
        case .page(.monitor): MonitorPage(model: model)
        case .page(.battery): BatteryPage(model: model)
        case .page(.cleaning): CleaningPage(model: model)
        case .page(.music): MusicPage(model: model)
        case .page(.timer): TimerPage(model: model)
        case .page(.calendar): CalendarPage(model: model)
        case .page(.downloads): DownloadsPage(model: model)
        case .page(.sound): SoundPage(model: model)
        case .page(.controls): ControlPage(model: model)
        case .page(.clipboard): ClipboardPage(model: model)
        case .page(.notes): NotesPage(model: model)
        case .page(.camera): CameraPage(model: model)
        case .page(.capture): CapturePage(model: model)
        case .page(.files): FilesPage(model: model)
        case .page(.tools): ToolsPage(model: model)
        case .page(.watch): WatchPage(model: model)
        case .page(.setups): SetupsPage(model: model)
        case .page(.accessories): AccessoriesPage(model: model)
        case .page(.cooler): CoolerIslandPage(model: model)
        case .page(.notifications): NotificationsPage(model: model)
        case .all: AllPage(model: model)
        }
    }
}

/// Pages left and right of the camera. A page that has no place here is reached through "Semua" and marks that tab.
private struct TabRow: View {
    let model: IslandModel
    let tab: IslandTab
    @Namespace private var space
    /// Its own: the mark of the page must not fly to the pin.
    @Namespace private var pinSpace

    var body: some View {
        let tabs = IslandTabs(model.pages)
        HStack(spacing: IslandTabs.gap) {
            ForEach(tabs.left) { button(.page($0)) }
            IslandTabButton(
                icon: .pin, tip: model.isPinned ? t("Lepas sematan") : t("Sematkan biar tetap kebuka"), selected: model.isPinned, space: pinSpace
            ) { model.setPinned(!model.isPinned) }
            Spacer(minLength: model.notch.notch.width)
            ForEach(tabs.right) { button(.page($0)) }
            button(.all)
            IslandTabButton(icon: .settings2, tip: t("Setelan"), selected: false, space: space) { model.leave(for: "settings") }
        }
        .padding(.horizontal, IslandTabs.margin)
        .padding(.top, 7)
        .frame(height: max(32, model.notch.notch.height))
    }

    private var shown: IslandTab {
        switch tab {
        case .page(.agent), .page(.monitor), .page(.battery), .page(.music), .page(.setups), .all: tab
        case .page: .all
        }
    }

    private func button(_ target: IslandTab) -> some View {
        IslandTabButton(icon: target.icon, tip: target.name, selected: shown == target, space: space) { model.show(target) }
    }
}

private struct IslandTabButton: View {
    let icon: IconName
    let tip: String
    let selected: Bool
    let space: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        // Up to the edge of the screen and to the next tab.
        ReachingButton(x: IslandTabs.gap / 2, y: 7, action: action) {
            Icon(icon, size: 16)
                .foregroundStyle(selected ? Ink.onLight : Ink.text)
                .frame(width: IslandTabs.button, height: 26)
                .background {
                    if selected {
                        Capsule().fill(Ink.text).matchedGeometryEffect(id: "selected", in: space)
                    } else if hovering {
                        Capsule().fill(Ink.tank)
                    }
                }
        }
        .onHover { hovering = $0 }
        .help(tip)
        .accessibilityLabel(tip)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension IslandTab {
    @MainActor var icon: IconName {
        switch self {
        case .page(.agent): .bot
        case .page(.monitor): .gauge
        case .page(.battery): .batteryMedium
        case .page(.music): .music
        case .page(.setups): .appWindow
        case .page, .all: .layoutGrid
        }
    }

    var name: String {
        switch self {
        case .page(let page): page.title
        case .all: t("Semua")
        }
    }
}

extension IslandPage {
    var title: String {
        switch self {
        case .agent: t("Agent")
        case .monitor: t("Mac")
        case .battery: t("Baterai")
        case .cleaning: t("Bersihkan")
        case .music: t("Musik")
        case .timer: t("Timer")
        case .notifications: t("Notifikasi")
        case .calendar: t("Kalender")
        case .downloads: t("Unduhan")
        case .sound: t("Suara")
        case .clipboard: t("Papan klip")
        case .notes: t("Catatan")
        case .camera: t("Kamera")
        case .capture: t("Tangkapan")
        case .files: t("File")
        case .controls: t("Kontrol")
        case .tools: t("Alat")
        case .watch: t("Pantau")
        case .setups: t("Setup")
        case .accessories: t("Aksesori")
        case .cooler: t("Pendingin")
        }
    }
}

/// One line that says why a page has nothing to show, with the way out.
struct PageNote: View {
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Text(text).font(.awet(14, .medium)).foregroundStyle(Ink.text).multilineTextAlignment(.center)
            if let button { PillButton(title: button, action: action) }
        }
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity)
    }
}
