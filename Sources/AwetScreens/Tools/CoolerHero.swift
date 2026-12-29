import AwetCore
import AwetUI
import SwiftUI

/// The hottest chip temperature, its scale with the float, three readings and the one line about holds.
struct CoolerHero: View {
    let size: CGSize
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let cooler = services.cooler
        let chip = cooler.chip
        let reading = cooler.reading
        let isLive = cooler.link == .connected
        let watts = services.system.vitals?.systemWatts
        let note = CoolerFacts.note(
            holds: cooler.holds, air: cooler.air,
            usesWeather: CoolerFacts.usesWeather(place: cooler.currentPlace, air: cooler.air), hasLocation: cooler.hasLocationPermission)
        CoolerCard(size: size, isConnected: isLive, fanTurns: (reading?.rpm ?? 0) > 0) {
            ChipScale(height: size.height, chip: CoolerFacts.hottest(chip), limit: CoolerFacts.limit(cooler.rules))
            VStack(alignment: .leading, spacing: 0) {
                Text(CoolerFacts.degrees(CoolerFacts.hottest(chip)))
                    // A dash in the size of the digits would read as a white block.
                    .font(.awet(CoolerFacts.hottest(chip) == nil ? 56 : 96, .bold))
                    .tracking(-3)
                    .foregroundStyle(CoolerFacts.hottest(chip) == nil ? Color.onTank2 : .onTank)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: 105)
                    .accessibilityLabel(t("Suhu chip"))
                    .accessibilityValue(CoolerFacts.degrees(CoolerFacts.hottest(chip)))
                HStack(spacing: 20) {
                    value(.cpu, t("Prosesor"), CoolerFacts.degrees(chip?.cpuC))
                    value(.package, t("Grafis"), CoolerFacts.degrees(chip?.gpuC))
                    value(.zap, t("Daya Mac"), CoolerFacts.watts(watts))
                }
                .frame(height: 20)
                if let note { pill(note).padding(.top, 9) }
            }
            .offset(x: 84, y: 36)
        }
    }

    private func value(_ icon: IconName, _ label: String, _ value: String) -> some View {
        HStack(spacing: 7) {
            Icon(icon, size: 18, color: .onTank2)
            Text(value).font(.awet(15)).foregroundStyle(Color.onTank).lineLimit(1).fixedSize()
        }
        .tip("\(label) \(value)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func pill(_ note: CoolerFacts.Note) -> some View {
        HStack(spacing: 8) {
            Icon(note.icon, size: 15, color: .onWater)
            Text(note.text).font(.awet(13)).lineLimit(1).fixedSize()
            if note.asksLocation {
                Button { services.cooler.requestLocationPermission() } label: {
                    Text(t("Izinkan")).font(.awet(12, .bold)).foregroundStyle(Color.onTank)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(Color.onWater, in: Capsule(style: .circular))
                }
                .buttonStyle(AwetPress(radius: 11))
            }
        }
        .foregroundStyle(Color.onWater)
        .padding(.leading, 12)
        .padding(.trailing, note.asksLocation ? 3 : 12)
        .frame(height: 28)
        .background(Color.water, in: Capsule(style: .circular))
    }
}

/// 20 to 100 degrees from the bottom up, with the orange float at the top step.
private struct ChipScale: View {
    let height: CGFloat
    let chip: Double?
    let limit: Double

    var body: some View {
        let top: CGFloat = 26
        let length: CGFloat = height - 74
        let fill: CGFloat = chip.map { length * CoolerFacts.scale($0) } ?? 0
        let mark: CGFloat = top + length - length * CoolerFacts.scale(limit)
        ZStack(alignment: .topLeading) {
            Capsule(style: .circular).fill(Color(.sRGB, red: 0.20, green: 0.21, blue: 0.18))
                .frame(width: 12, height: length).offset(x: 38, y: top)
            if fill > 0 {
                Capsule(style: .circular).fill(Color.water).frame(width: 12, height: max(12, fill)).offset(x: 38, y: top + length - max(12, fill))
            }
            ForEach([40.0, 60, 80], id: \.self) { mark in
                Rectangle().fill(Color.onTank2.opacity(0.5)).frame(width: 6, height: 1)
                    .offset(x: 54, y: top + length - length * CoolerFacts.scale(mark))
            }
            Text(CoolerFacts.degrees(limit))
                .font(.awet(12, .bold))
                .foregroundStyle(Color.onWater)
                .frame(width: 40, height: 20)
                .background(Color.float, in: Capsule(style: .circular))
                .offset(x: 24, y: mark - 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Tenaga penuh mulai %@", CoolerFacts.degrees(limit)))
    }
}
