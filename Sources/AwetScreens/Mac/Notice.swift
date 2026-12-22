import AwetCore
import AwetUI
import SwiftUI

/// One line about an action that failed or can be taken back, at the bottom of a page.
struct Notice: Equatable {
    var text: String
    var icon: IconName = .triangleAlert
    var button: String = ""
}

struct NoticeBar: View {
    @Binding var notice: Notice?
    var action: () -> Void = {}
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        ZStack {
            if let notice {
                HStack(spacing: 10) {
                    Icon(notice.icon, size: 17, color: notice.icon == .triangleAlert ? .floatText : .ink)
                    Text(notice.text).font(.note).foregroundStyle(Color.ink).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !notice.button.isEmpty {
                        PillButton(notice.button, look: .primary, height: 30, action: action)
                    }
                    RoundButton(.x, label: t("Tutup"), size: 28, look: .inset) { self.notice = nil }
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: 560)
                .background(Color.card, in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(Color.hairline, lineWidth: 1) }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onAppear { AccessibilityNotification.Announcement(notice.text).post() }
            }
        }
        .animation(isStill ? nil : Motion.card, value: notice)
    }
}

extension View {
    /// Shows `notice` over the bottom edge of a page.
    func notice(_ notice: Binding<Notice?>, action: @escaping () -> Void = {}) -> some View {
        overlay(alignment: .bottom) { NoticeBar(notice: notice, action: action).padding(.bottom, 4) }
    }
}

/// A question with a way out, for things that cannot be taken back. Escape and a click outside cancel.
struct ConfirmCard: View {
    let icon: IconName
    let title: String
    let detail: String
    let button: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(icon, size: 22)
                Text(title).font(.cardTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(detail).font(.note).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 44, action: cancel)
                PillButton(button, icon: icon, width: .infinity, height: 44, action: confirm)
            }
        }
        .foregroundStyle(Color.ink)
    }
}
