import AwetCore
import AwetUI
import SwiftUI

/// Step 2: two objects that fill once their permission is given. Both can be skipped.
struct WelcomePermissions: View {
    let model: WelcomeModel
    let size: CGSize

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            WelcomePermissionTile(
                kind: .hardDrive, title: t("Akses disk"), purpose: t("Buat nemuin sampah"),
                waiting: t("Nyalain Awet di daftarnya"), busy: t("Lagi dicek"), state: model.disk
            ) {
                if model.disk == .waiting { Task { await model.recheckDisk() } } else { model.openDiskSettings() }
            }
            if model.controlsBattery {
                WelcomePermissionTile(
                    kind: .plugZap, title: t("Izin baterai"), purpose: t("Buat nyetop ngecas"),
                    waiting: "", busy: t("Mac minta kata sandi sekali"), state: model.battery
                ) { Task { await model.allowBattery() } }
            }
        }
        .frame(width: size.width)
        .offset(y: 92 + (size.height - Metrics.windowSize.height) / 2)
    }
}

private struct WelcomePermissionTile: View {
    let kind: VesselKind
    let title: String
    let purpose: String
    let waiting: String
    let busy: String
    let state: WelcomePermission
    let action: () -> Void

    private var isGiven: Bool { state == .given }
    private var level: Double {
        switch state {
        case .missing: 8
        case .waiting: 30
        case .busy: 50
        case .given: 90
        case .failed: 14
        }
    }
    private var word: String {
        switch state {
        case .waiting: waiting
        case .busy: busy
        default: purpose
        }
    }
    private var failure: String { if case .failed(let text) = state { text } else { "" } }
    private var button: String {
        switch state {
        case .waiting: t("Cek lagi")
        case .failed: t("Coba lagi")
        default: t("Izinkan")
        }
    }

    var body: some View {
        ShelfTile(
            title, word: word, size: CGSize(width: 280, height: 376), objectSize: CGSize(width: 185, height: 185),
            label: [title, word, isGiven ? t("udah diizinin") : failure].filter { !$0.isEmpty }.joined(separator: ", ")
        ) {
            Vessel(kind, size: 185, level: level, color: failure.isEmpty ? .water : .float)
        } corner: {
            IconShape(name: .check)
                .trim(from: 0, to: isGiven ? 1 : 0)
                .stroke(Color.waterText, style: StrokeStyle(lineWidth: 20 / 12, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
                .motion(Motion.slide, value: isGiven)
                .accessibilityHidden(true)
        } footer: {
            if !isGiven {
                PillButton(button, width: button == t("Izinkan") && state != .busy ? 87 : nil, height: 36, isBusy: state == .busy, action: action)
                    .accessibilityLabel("\(button), \(title)")
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if !failure.isEmpty {
                Text(failure)
                    .font(.awet(12, .medium))
                    .foregroundStyle(Color.floatText)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 250)
                    .offset(y: 338)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .motion(Motion.card, value: state)
    }
}
