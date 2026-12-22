import AwetCore
import AwetUI
import SwiftUI

/// Holds the reader's token only while it is on screen.
struct MonitorPage: View {
    let model: IslandModel
    @State private var token: AnyObject?

    var body: some View {
        Group {
            if let vitals = model.services.system.vitals {
                HStack(alignment: .bottom, spacing: 12) {
                    item(.cpu, vitals.cpu, Words.percent(vitals.cpu), t("Prosesor"), hot: vitals.cpu > 0.9)
                    let memory = share(vitals.memoryUsedBytes, vitals.memoryTotalBytes)
                    item(.memoryStick, memory, Fmt.size(vitals.memoryUsedBytes).value, t("Memori"), hot: memory > 0.92)
                    if let gpu = vitals.gpu { item(.gauge, gpu, Words.percent(gpu), t("GPU"), hot: gpu > 0.95) }
                    if let heat = vitals.temperatureC {
                        item(.thermometer, (heat - 15) / 80, Fmt.celsius(heat), t("Suhu"), hot: heat > 90)
                    }
                    let disk = model.services.cleanup.disk
                    let used = 1 - share(disk.freeBytes, disk.totalBytes)
                    let free = Fmt.size(disk.freeBytes)
                    item(.hardDrive, used, free.value, t("%@ kosong", free.unit), hot: used > 0.9)
                }
                .frame(maxWidth: .infinity)
            } else {
                PageNote(text: t("Lagi baca Mac kamu..."))
            }
        }
        .frame(height: 150)
        .offset(y: 12)
        .onAppear { token = model.services.system.startVitals() }
        .onDisappear { token = nil }
    }

    private func item(_ kind: VesselKind, _ level: Double, _ value: String, _ label: String, hot: Bool) -> some View {
        Button { model.leave(for: "mac") } label: {
            ShelfItem(width: 100, value: value, label: label) {
                IslandVessel(kind, size: 74, level: min(max(level, 0), 1), color: hot ? Ink.float : Ink.water)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(label) \(value)")
    }

    private func share(_ part: Int64, _ whole: Int64) -> Double { whole > 0 ? Double(part) / Double(whole) : 0 }
}
