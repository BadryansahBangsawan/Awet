import AwetCore
import AwetUI
import SwiftUI

/// What Awet may interrupt for: the master switch, one per SSD notification and one for a known cooler.
struct NoticeCard: View {
    let preferences: Preferences
    var showsCooler = false
    let done: () -> Void
    private let switches = StorageNoticeSwitches()
    /// UserDefaults is not observed; this redraws after a change.
    @State private var changes = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Icon(.bell, size: 22)
                Text(t("Notifikasi")).font(.cardTitle)
            }
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
            row(t("Semua notifikasi"), isOn: preferences.notifications) { preferences.notifications = $0 }
            Color.hairline.frame(height: 1)
            ForEach(StorageNotice.Kind.allCases, id: \.self) { kind in
                row(StorageNoticeSwitches.title(kind), isOn: switches.isOn(kind)) {
                    switches.set(kind, $0)
                    changes += 1
                }
                .disabled(!preferences.notifications)
                .opacity(preferences.notifications ? 1 : 0.45)
            }
            .id(changes)
            if showsCooler {
                row(t("Pendingin"), isOn: switches.isCoolerOn) {
                    switches.setCooler($0)
                    changes += 1
                }
                .disabled(!preferences.notifications)
                .opacity(preferences.notifications ? 1 : 0.45)
                // The same way of redrawing as the rows above.
                .id(changes)
            }
            PillButton(t("Selesai"), icon: .check, width: .infinity, height: 44, action: done)
        }
    }

    private func row(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.body13).foregroundStyle(Color.ink).lineLimit(2).accessibilityHidden(true)
            Spacer(minLength: 8)
            TubeSwitch(isOn: isOn, label: title, onChange: set)
        }
    }
}
