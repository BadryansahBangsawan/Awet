import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// The limit does not hold: the cutoff failed, the helper is missing, or another app interferes.
struct BatteryTrouble: View {
    let face: BatteryFace
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        BatteryTank(face: face, height: roomSize.height - (face.need == .cutoffFailed ? 224 : 264), numberSize: 112)
        switch face.need {
        case .conflict(let app): ConflictTile(app: app)
        case .helper: HelperTile()
        default: CutoffFailed()
        }
    }
}

private struct CutoffFailed: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var working = false
    @State private var copied = false

    var body: some View {
        let battery = services.battery
        let size = CGSize(width: (roomSize.width - 24) / 3, height: 212)
        let object = CGSize(width: 114, height: 114)
        HStack(spacing: Metrics.gap) {
            ShelfTile(
                t("Coba lagi"), size: size, objectSize: object, hint: t("Suruh Mac berhenti ngecas sekali lagi"),
                action: { run { await battery.retryCutoff() } }
            ) { Vessel(.rotateCcw, size: 114, level: working ? 60 : 20, color: .float) }
            ShelfTile(
                t("Cabut dulu"), size: size, objectSize: object, hint: t("Colokan diputus dari sini, Mac pakai baterai"),
                action: { run { await battery.setMode(.batteryOnly) } }
            ) { Vessel(solid: .plug, size: 114) }
            ShelfTile(
                copied ? t("Udah disalin") : t("Salin laporan"), size: size, objectSize: object, hint: t("Isinya cuma data baterai"),
                action: copy
            ) { Vessel(solid: .copy, size: 114) } corner: {
                if copied { Icon(.check, size: 20, color: .waterText).transition(.scale) }
            }
            .motion(Motion.snap, value: copied)
        }
        .disabled(working)
    }

    private func run(_ work: @escaping @MainActor () async -> Void) {
        guard !working else { return }
        working = true
        Task {
            await work()
            working = false
        }
    }

    private func copy() {
        Task {
            let report = await services.battery.diagnosticReport()
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(report, forType: .string)
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

private struct HelperTile: View {
    @Environment(\.services) private var services: AppServices
    @State private var working = false
    var body: some View {
        FixTile(
            title: t("Izin baterai"), word: t("Buat nyetop ngecas, minta kata sandi Mac sekali"), button: t("Izinkan"), working: working,
            object: Vessel(.plugZap, size: 114, level: working ? 50 : 8)
        ) {
            working = true
            Task {
                await services.battery.installHelper()
                working = false
            }
        }
    }
}

private struct ConflictTile: View {
    let app: String
    @Environment(\.services) private var services: AppServices
    @State private var working = false
    var body: some View {
        FixTile(
            title: t("%@ juga ngatur ngecas", app), word: t("Tutup app itu dulu biar nggak rebutan"), button: t("Udah, coba lagi"),
            working: working, object: Vessel(.shieldAlert, size: 114, level: 20, color: .float)
        ) {
            working = true
            Task {
                await services.battery.retryCutoff()
                working = false
            }
        }
    }
}

private struct FixTile: View {
    let title: String
    let word: String
    let button: String
    let working: Bool
    let object: Vessel
    let action: () -> Void
    @Environment(\.roomSize) private var roomSize: CGSize
    var body: some View {
        ShelfTile(
            title, word: word, size: CGSize(width: min(420, roomSize.width), height: 212), objectSize: CGSize(width: 114, height: 114)
        ) { object } footer: {
            PillButton(button, height: 32, isBusy: working, action: action)
        }
        .frame(maxWidth: .infinity)
    }
}
