import AwetCore
import AwetUI
import SwiftUI

struct MonitorPage: View {
    let model: IslandModel

    var body: some View {
        Group {
            if let vitals = model.services.system.vitals {
                HStack(alignment: .bottom, spacing: 12) {
                    item(.cpu, vitals.cpu, Words.percent(vitals.cpu), t("Prosesor"), hot: vitals.cpu > 0.9)
                    let memory = share(vitals.memoryUsedBytes, vitals.memoryTotalBytes)
                    item(.memoryStick, memory, Self.memory(vitals), t("Memori"), hot: memory > 0.92)
                    if let gpu = vitals.gpu { item(.gauge, gpu, Words.percent(gpu), t("GPU"), hot: gpu > 0.95) }
                    if let heat = vitals.chip?.hottestC {
                        thermometer(heat, t("Suhu chip"))
                    } else if let heat = vitals.temperatureC {
                        thermometer(heat, t("Suhu baterai"))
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
    }

    private func thermometer(_ celsius: Double, _ label: String) -> some View {
        item(.thermometer, (celsius - 15) / 80, Fmt.celsius(celsius), label, hot: celsius > 90)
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

    /// "9,4", in the gigabytes the memory of this Mac is counted in.
    static func memory(_ vitals: SystemVitals) -> String { MemoryScale(total: vitals.memoryTotalBytes).size(vitals.memoryUsedBytes).value }

    private func share(_ part: Int64, _ whole: Int64) -> Double { whole > 0 ? Double(part) / Double(whole) : 0 }
}
