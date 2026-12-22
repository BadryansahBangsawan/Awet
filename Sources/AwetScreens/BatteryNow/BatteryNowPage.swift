import AwetCore
import AwetUI
import SwiftUI

/// Baterai, Sekarang: the tank, the power flow, four readings and today.
struct BatteryNowPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let battery = services.battery
        VStack(spacing: Metrics.gap) {
            if let status = battery.status {
                let face = BatteryFace(status)
                if face.need == .nothing || face.need == .unsupported {
                    BatteryNormal(status: status, face: face)
                } else {
                    BatteryTrouble(face: face)
                }
            } else {
                NoBattery()
            }
        }
        .overlay(alignment: .bottom) { ErrorNotice(message: battery.lastError) }
    }
}

private struct BatteryNormal: View {
    let status: BatteryStatus
    let face: BatteryFace
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var samples: [BatterySample] = []
    @State private var asksCap = false

    var body: some View {
        let battery = services.battery
        let spare: CGFloat = max(0, roomSize.height - 524)
        let day: Date = Calendar.current.startOfDay(for: status.reading.date)
        BatteryTank(face: face, height: 206 + (spare * 0.6).rounded(), numberSize: 92)
            .overlay(alignment: .topLeading) { if battery.helperUpdateAvailable { HelperUpdateButton() } }
        PowerFlow(
            face: face, width: roomSize.width, setMode: { await battery.setMode($0) }, cap: battery.settings.maxBatteryWatts,
            openCap: { asksCap = true })
        BatteryReadings(reading: status.reading)
        DayChart(samples: samples, limit: face.limit, dayStart: day, now: status.reading.date) {
            navigator.open(.battery, page: "history")
        }
        .frame(height: 108 + (spare * 0.4).rounded())
        // A new sample arrives every few minutes at most; reading again each quarter hour is enough.
        .task(id: Int(status.reading.date.timeIntervalSince1970 / 900)) { samples = await battery.samples(since: day) }
        .modalCard(isPresented: $asksCap, width: WattCapCard.width) { WattCapCard { asksCap = false }.services(services) }
        .onAppear(perform: takeRequest)
        .onChange(of: navigator.request) { takeRequest() }
    }

    /// `wattcap` from elsewhere opens the card.
    private func takeRequest() {
        guard navigator.request == "wattcap" else { return }
        asksCap = true
        navigator.request = nil
    }
}

/// Awet was updated, the helper that holds the limit was not.
private struct HelperUpdateButton: View {
    @Environment(\.services) private var services: AppServices
    @State private var working = false

    var body: some View {
        PillButton(t("Perbarui izin baterai"), icon: .refreshCw, look: .card, height: 32, isBusy: working) {
            working = true
            Task {
                await services.battery.installHelper()
                working = false
            }
        }
        .tip(t("Izin baterai perlu diperbarui"), t("Awet udah versi baru, pembantu baterainya belum. Butuh sekali password admin."))
        .padding(14)
    }
}

struct BatteryTank: View {
    let face: BatteryFace
    let height: CGFloat
    let numberSize: CGFloat
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let canLimit: Bool = face.need == .nothing || face.need == .cutoffFailed
        Tank(
            level: face.level, label: t("Baterai"), spoken: face.spoken, number: TankNumber(face.percent, size: numberSize),
            status: face.status, flows: face.isCharging, showsScale: true,
            floats: canLimit ? LimitEditor(battery: services.battery).floats(face) : [])
            .frame(height: height)
    }
}

private struct BatteryReadings: View {
    let reading: BatteryReading
    var body: some View {
        let health: String = Fmt.number(reading.healthPercent)
        InfoStrip {
            Reading(.thermometer, t("Suhu"), Fmt.celsius(reading.temperatureC), detail: t("Paling awet di bawah 35 °C"))
            Reading(.heartPulse, t("Kesehatan"), "\(health)%", detail: t("Baterai masih bisa nampung %@%% dari waktu baru", health))
            Reading(.repeat, t("Siklus"), "\(reading.cycleCount)", detail: t("Berapa kali baterai habis lalu penuh lagi"))
            Reading(
                .batteryFull, t("Kapasitas"), "\(Fmt.number(Double(reading.nominalMAh))) mAh",
                detail: t("Waktu baru %@ mAh", Fmt.number(Double(reading.designMAh))))
        }
    }
}

/// A desktop Mac, or the moment before the first reading.
private struct NoBattery: View {
    @Environment(\.isStill) private var isStill: Bool
    @State private var waited = false
    var body: some View {
        Group {
            if waited || isStill {
                StateMessage(.batteryMedium, level: 0, title: t("Nggak ada baterai"), detail: t("Mac ini jalan langsung dari colokan"))
            } else {
                Spinner(size: 28).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            waited = true
        }
    }
}

/// The last action that failed, in plain words, until it is closed or a new one replaces it.
struct ErrorNotice: View {
    let message: String?
    @State private var closed: String?
    var body: some View {
        ZStack {
            if let message, message != closed {
                HStack(spacing: 10) {
                    Icon(.triangleAlert, size: 18, color: .primaryIcon)
                    Text(message).font(.body13).foregroundStyle(Color.onPrimary).lineLimit(2)
                    RoundButton(.x, label: t("Tutup"), size: 24, look: .primary) { closed = message }
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .padding(.vertical, 8)
                .background(Color.primaryFill, in: RoundedRectangle(cornerRadius: 20, style: .circular))
                .padding(10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(Motion.card, value: message)
        .motion(Motion.card, value: closed)
        .onChange(of: message) { if message == nil { closed = nil } }
    }
}
