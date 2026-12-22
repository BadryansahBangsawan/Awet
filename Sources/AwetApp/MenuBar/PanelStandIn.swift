import AwetCore
import AwetScreens
import AwetUI
import SwiftUI

/// Holds the popover until `PanelView` from AwetScreens arrives: the battery and a way into the window.
struct PanelStandIn: View {
    let open: (Room) -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        VStack(spacing: Metrics.gap) {
            Vessel(.folder, size: 62, level: services.battery.status?.reading.level ?? 0)
            Text(services.battery.status.map { "\($0.reading.percent)%" } ?? t("Baterai belum kebaca"))
                .font(.value).foregroundStyle(Color.ink)
            PillButton(t("Buka Awet"), icon: .arrowRight, look: .primary, width: .infinity) { open(.summary) }
        }
        .padding(16)
        .frame(width: 300)
        .background(Color.canvas)
    }
}
