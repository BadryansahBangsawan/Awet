import AwetCore
import AwetUI
import SwiftUI

/// The menu bar panel, 300 wide. Host it as `AwetRoot { PanelView { room in ... } }.services(services)`.
/// While its window is closed nothing is drawn, so nothing can move.
public struct PanelView: View {
    public static let width: CGFloat = 300

    private let open: @MainActor (Room) -> Void
    @State private var presence = PanelPresenceState()
    @State private var height: CGFloat = 410

    /// `open` brings the main window to a room.
    public init(open: @escaping @MainActor (Room) -> Void = { _ in }) { self.open = open }

    public var body: some View {
        Group {
            if presence.isOpen {
                PanelContent(open: open)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            } else {
                Color.canvas.frame(height: height)
            }
        }
        .frame(width: Self.width)
        .background(PanelProbe { presence.report(hasWindow: $0, isVisible: $1) })
    }
}

private struct PanelContent: View {
    let open: @MainActor (Room) -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let battery = services.battery
        VStack(spacing: 8) {
            if let status = battery.status {
                let face = BatteryFace(status)
                tank(face)
                PowerFlow(face: face, width: 280, compact: true) { await battery.setMode($0) }
                if face.need != .nothing {
                    PanelTrouble(need: face.need)
                } else if battery.helperUpdateAvailable {
                    PanelTrouble(need: .helperUpdate)
                } else {
                    PanelDisk(open: open)
                }
            } else {
                missing
                PanelDisk(open: open)
            }
            if let error = battery.lastError {
                Text(error)
                    .font(.awet(12, .medium))
                    .foregroundStyle(Color.floatText)
                    .multilineTextAlignment(.center)
                    .frame(width: 280)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                RoundButton(.appWindow, label: t("Buka Awet"), size: 32, look: .bare) { open(.summary) }
                Spacer()
                RoundButton(.settings2, label: t("Setelan"), size: 32, look: .bare) { open(.settings) }
            }
            .frame(width: 280, height: 32)
        }
        .padding(10)
        .background(Color.canvas)
        // The panel is built on every opening, and the last scan may be days old.
        .onAppear {
            services.cleanup.refreshDiskAccess()
            services.cleanup.refreshDisk()
        }
    }

    private func tank(_ face: BatteryFace) -> some View {
        let canLimit: Bool = face.need == .nothing || face.need == .cutoffFailed
        let floats: [TankFloat] = canLimit ? LimitEditor(battery: services.battery).floats(face) : []
        return Tank(
            level: face.level, label: t("Baterai"), spoken: face.spoken, number: TankNumber(face.percent, size: 84),
            status: face.status, flows: face.isCharging, showsScale: true, floats: floats, action: { open(.battery) })
            .frame(width: 280, height: 214)
    }

    private var missing: some View {
        VStack(spacing: 8) {
            Vessel(.batteryMedium, size: 72, level: 0)
            Text(t("Nggak ada baterai")).font(.awet(16)).foregroundStyle(Color.onTank)
        }
        .frame(width: 280, height: 140)
        .background(Color.tank, in: RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .accessibilityElement(children: .combine)
    }
}

private struct PanelRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 9)
            .frame(width: 280, height: 48)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .circular))
    }
}

/// Free space, and the way to drain what can be drained. Draining itself asks first, in the window.
private struct PanelDisk: View {
    let open: @MainActor (Room) -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let cleanup = services.cleanup
        let junk = JunkState(cleanup)
        PanelRow {
            Icon(.hardDrive, size: 20, color: .ink)
            Text(Fmt.bytes(cleanup.disk.freeBytes))
                .font(.body13)
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(t("Kosong %@", Fmt.bytes(cleanup.disk.freeBytes)))
            switch junk {
            case .scanning:
                Spinner(size: 18)
            case .found(let bytes):
                PillButton(Fmt.bytes(bytes), icon: junk.icon, height: 32) { open(.cleanup) }
                    .accessibilityLabel(t("Kuras %@", Fmt.bytes(bytes)))
                    .fixedSize()
            case .needsAccess, .unchecked, .clean:
                PillButton(junk.words, icon: junk == .clean ? .check : junk.icon, look: .inset, height: 32) { open(.cleanup) }
                    // The free space leaves it the room; without this the words are cut off.
                    .fixedSize()
            }
        }
    }
}

/// Stands in for the disk row while the limit is not holding.
private struct PanelTrouble: View {
    let need: BatteryFace.Need
    @Environment(\.services) private var services: AppServices
    @State private var isBusy = false
    @State private var copied = false

    var body: some View {
        PanelRow {
            Icon(.shieldAlert, size: 20, color: .floatText)
            Text(message)
                .font(.body13)
                .foregroundStyle(Color.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch need {
            case .cutoffFailed:
                RoundButton(copied ? .check : .copy, label: t("Salin laporan"), size: 32, look: .inset) { copy() }
                PillButton(t("Coba lagi"), height: 32, isBusy: isBusy) { run { await services.battery.retryCutoff() } }
            case .helper:
                PillButton(t("Pasang"), height: 32, isBusy: isBusy) { run { await services.battery.installHelper() } }
            case .helperUpdate:
                PillButton(t("Perbarui"), height: 32, isBusy: isBusy) { run { await services.battery.installHelper() } }
            default:
                EmptyView()
            }
        }
    }

    private var message: String {
        switch need {
        case .cutoffFailed: t("Cabut dulu colokannya")
        case .helper: t("Izin baterai belum ada")
        case .helperUpdate: t("Izin baterai perlu diperbarui")
        case .conflict(let app): t("Tutup %@ biar Awet bisa ngatur", app)
        case .unsupported: t("Cas di Mac ini nggak bisa diatur")
        case .nothing: ""
        }
    }

    private func run(_ work: @escaping @MainActor () async -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await work()
            isBusy = false
        }
    }

    private func copy() {
        run {
            let report = await services.battery.diagnosticReport()
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(report, forType: .string)
        }
    }
}
