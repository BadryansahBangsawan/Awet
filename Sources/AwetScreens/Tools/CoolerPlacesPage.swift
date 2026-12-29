import AwetCore
import AwetUI
import SwiftUI

/// Tempat: the lowest plate here, the dew point of both airs, the choice for this Wi-Fi, and one card per known Wi-Fi.
struct CoolerPlacesPage: View {
    let model: CoolerPageModel
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let cooler = services.cooler
        VStack(alignment: .leading, spacing: 0) {
            hero
            HStack(spacing: 12) {
                CoolerSegments(
                    [("auto", IconName.sparkles, t("Otomatis")), ("ac", .airVent, t("Ruang AC")), ("cuaca", .cloudSun, t("Ikut cuaca"))],
                    selection: selected, label: t("Udara di Wi-Fi ini")
                ) { choice in
                    cooler.setAir(choice == "ac" ? .airConditioned : choice == "cuaca" ? .weather : nil, wifi: nil)
                }
                .disabled(cooler.currentPlace == nil)
                Spacer(minLength: 0)
                if CoolerFacts.showsWeatherSource(
                    current: cooler.currentPlace, places: cooler.places, air: cooler.air, outside: cooler.outsideDewPointC) {
                    CoolerWeatherSource()
                }
            }
            .padding(.top, 12)
            list.padding(.top, 20)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
    }

    private var selected: String? {
        guard let place = services.cooler.currentPlace else { return nil }
        return !place.isChosen ? "auto" : place.air == .airConditioned ? "ac" : "cuaca"
    }

    private var hero: some View {
        let cooler = services.cooler
        let height: CGFloat = roomSize.height - 274
        let warning = CoolerFacts.placeWarning(
            hasLocation: cooler.hasLocationPermission, link: cooler.link, current: cooler.currentPlace)
        return ZStack(alignment: .topLeading) {
            Color.tank
            VStack(alignment: .leading, spacing: 0) {
                Text(CoolerFacts.degrees(cooler.air.lowestPlateC))
                    .font(.awet(96, .bold)).tracking(-3).foregroundStyle(Color.onTank).fixedSize()
                    .frame(height: 105)
                Text(t("Pelat paling dingin di sini")).font(.awet(14, .medium)).foregroundStyle(Color.onTank2)
                if let warning { CoolerPill(note: warning).padding(.top, 14) }
            }
            .offset(x: 32, y: (height - 180) / 2)
            .accessibilityElement(children: .contain)
            HStack(spacing: 26) {
                DewVessel(dew: CoolerFacts.roomDewPointC, icon: .airVent, name: t("Embun ruang AC"), height: height - 100)
                DewVessel(dew: cooler.outsideDewPointC, icon: .cloudSun, name: t("Embun di luar"), height: height - 100)
            }
            .offset(x: roomSize.width - 300, y: 26)
        }
        .frame(width: roomSize.width, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
    }

    @ViewBuilder private var list: some View {
        let places = services.cooler.places
        let height: CGFloat = roomSize.height - (roomSize.height - 274) - 12 - 40 - 20
        if places.isEmpty {
            Text(t("Belum ada Wi-Fi yang diingat"))
                .font(.note).foregroundStyle(Color.ink2)
                .frame(width: roomSize.width, height: height)
        } else {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed((roomSize.width - 12) / 2), spacing: 12), count: 2), spacing: 12) {
                    ForEach(places) { place in card(place) }
                }
            }
            .frame(width: roomSize.width, height: height)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func card(_ place: CoolerPlace) -> some View {
        let lowest = CoolerFacts.lowestPlate(place.air, outside: services.cooler.outsideDewPointC)
        let air: String = place.air == .airConditioned ? t("Ruang AC") : t("Ikut cuaca")
        return Button { model.openPlace = place.wifi } label: {
            HStack(spacing: 0) {
                Icon(CoolerFacts.isHotspot(place.wifi) ? .smartphone : .wifi, size: 24, color: .ink).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.wifi).font(.awet(15)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        Icon(place.air == .airConditioned ? .airVent : .cloudSun, size: 14, color: .ink2)
                        Text(air).font(.awet(12, .medium)).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(CoolerFacts.degrees(lowest)).font(.awet(26, .bold)).foregroundStyle(Color.ink).fixedSize()
            }
            .padding(.trailing, 20)
            .frame(height: 72)
            .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
        }
        .buttonStyle(AwetPress(radius: Metrics.cardRadius, hoverScale: 1.01))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(place.wifi), \(air), \(t("paling dingin %@", CoolerFacts.degrees(lowest)))")
    }
}

/// The dew point of one air as water. Not a room temperature, so its name says "Embun".
private struct DewVessel: View {
    let dew: Double?
    let icon: IconName
    let name: String
    let height: CGFloat

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 24, bottomTrailingRadius: 24, topTrailingRadius: 8)
        let fill: CGFloat = dew.map { max(44, height * min(1, max(0, $0 / 35))) } ?? 0
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color(.sRGB, red: 0.20, green: 0.21, blue: 0.18)
                if dew != nil { Water().fill(Color.water).frame(height: fill) }
                Text(CoolerFacts.degrees(dew)).font(.awet(28, .bold))
                    .foregroundStyle(dew == nil ? Color.onTank2 : .onWater)
                    .padding(.bottom, 14)
            }
            .frame(width: 120, height: height)
            .clipShape(shape)
            Shelf(color: Color.onTank2.opacity(0.35)).frame(width: 120).padding(.top, 8)
            HStack(spacing: 7) {
                Icon(icon, size: 15, color: .onTank2)
                Text(name).font(.awet(13)).foregroundStyle(Color.onTank).fixedSize()
            }
            .padding(.top, 12)
        }
        .frame(width: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(CoolerFacts.degrees(dew))
    }

    private struct Water: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY + 4))
            let wave = r.width / 2
            for i in 0..<2 {
                let x = r.minX + CGFloat(i) * wave
                p.addQuadCurve(to: CGPoint(x: x + wave / 2, y: r.minY + 4), control: CGPoint(x: x + wave / 4, y: r.minY - 4))
                p.addQuadCurve(to: CGPoint(x: x + wave, y: r.minY + 4), control: CGPoint(x: x + wave * 0.75, y: r.minY + 12))
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }
}

/// Ruang AC, Ikut cuaca or Otomatis for one Wi-Fi, on a card over the page.
struct CoolerPlaceCard: View {
    /// Passed in: a card is drawn outside the page's environment.
    let cooler: any CoolerService
    let wifi: String
    let close: () -> Void

    var body: some View {
        let place = cooler.places.first { $0.wifi == wifi }
        let chosen: CoolerPlace.Air? = place.flatMap { $0.isChosen ? $0.air : nil }
        VStack(alignment: .leading, spacing: 2) {
            Text(wifi).font(.awet(15)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).frame(height: 30)
                .accessibilityAddTraits(.isHeader)
            CoolerAirRows(chosen: chosen, isEnabled: true) { air in
                cooler.setAir(air, wifi: wifi)
                close()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
