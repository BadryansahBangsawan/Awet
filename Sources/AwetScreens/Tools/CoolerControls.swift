import AwetCore
import AwetUI
import SwiftUI

/// Otomatis, Senyap, Maksimal, Mati.
struct CoolerModes: View {
    @Environment(\.services) private var services: AppServices

    private static let modes: [(CoolerMode, IconName)] = [(.automatic, .sparkles), (.silent, .moon), (.maximum, .snowflake), (.off, .power)]

    private func name(_ mode: CoolerMode) -> String {
        switch mode {
        case .automatic: t("Otomatis")
        case .silent: t("Senyap")
        case .maximum: t("Maksimal")
        case .off: t("Mati")
        }
    }

    var body: some View {
        let cooler = services.cooler
        HStack(spacing: 4) {
            ForEach(Self.modes, id: \.0) { mode, icon in
                let on = cooler.mode == mode
                Button { cooler.setMode(mode) } label: {
                    HStack(spacing: 8) {
                        Icon(icon, size: 16, color: on ? .primaryIcon : .ink)
                        Text(name(mode)).font(.awet(13)).foregroundStyle(on ? Color.onPrimary : .ink).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 15)
                    .frame(height: 34)
                    .background(on ? Color.primaryFill : .clear, in: Capsule(style: .circular))
                }
                .buttonStyle(AwetPress(radius: 17))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: 40)
        .background(Color.card, in: Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Mode pendingin"))
    }
}

/// The button that names the air in use and opens the menu of places.
struct CoolerPlaceButton: View {
    @Binding var isOpen: Bool
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let cooler = services.cooler
        let weather = CoolerFacts.usesWeather(place: cooler.currentPlace, air: cooler.air)
        let name: String = weather ? t("Ikut cuaca") : t("Ruang AC")
        Button { isOpen.toggle() } label: {
            HStack(spacing: 8) {
                Icon(weather ? .cloudSun : .airVent, size: 17, color: .ink)
                Text(name).font(.awet(13)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                Icon(.chevronDown, size: 14, color: .ink2)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Color.card, in: Capsule(style: .circular))
        }
        .buttonStyle(AwetPress(radius: 20))
        .accessibilityLabel(t("Udara di sini: %@", name))
    }
}

/// Ruang AC, Ikut cuaca, or let Awet choose, for the Wi-Fi the Mac is on.
struct CoolerPlaceMenu: View {
    @Binding var isOpen: Bool
    @Environment(\.services) private var services: AppServices

    static let weatherSite = URL(string: "https://open-meteo.com/")

    var body: some View {
        let cooler = services.cooler
        let place = cooler.currentPlace
        let chosen: CoolerPlace.Air? = place.flatMap { $0.isChosen ? $0.air : nil }
        VStack(alignment: .leading, spacing: 2) {
            Text(place?.wifi ?? t("Nyambung Wi-Fi dulu biar bisa milih"))
                .font(.awet(12, .medium)).foregroundStyle(Color.ink2).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).frame(height: 22)
            row(.airVent, t("Ruang AC"), on: place != nil && chosen == .airConditioned, enabled: place != nil) {
                choose(.airConditioned)
            }
            row(.cloudSun, t("Ikut cuaca"), on: place != nil && chosen == .weather, enabled: place != nil) { choose(.weather) }
            row(.sparkles, t("Otomatis"), on: place != nil && chosen == nil, enabled: place != nil) { choose(nil) }
            if !cooler.hasLocationPermission {
                row(.mapPin, t("Izinkan lokasi"), on: false, enabled: true) {
                    cooler.requestLocationPermission()
                    isOpen = false
                }
            }
            if CoolerFacts.usesWeather(place: place, air: cooler.air), let site = Self.weatherSite {
                Link(destination: site) {
                    Text(t("Data cuaca: Open-Meteo")).font(.awet(12, .medium)).underline().foregroundStyle(Color.waterText)
                        .padding(.horizontal, 10).frame(height: 26)
                }
            }
        }
        .padding(6)
        .frame(width: 220, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular).stroke(Color.hairline, lineWidth: 1))
        .background {
            // Escape closes it.
            Button("") { isOpen = false }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private func choose(_ air: CoolerPlace.Air?) {
        services.cooler.setAir(air, wifi: nil)
        isOpen = false
    }

    private func row(_ icon: IconName, _ name: String, on: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Icon(icon, size: 16, color: .ink)
                Text(name).font(.awet(13)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                if on { Icon(.check, size: 15, color: .ink) }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(on ? Color.inset : .clear, in: RoundedRectangle(cornerRadius: 10, style: .circular))
        }
        .buttonStyle(AwetPress(radius: 10, hoverScale: 1.01))
        .disabled(!enabled)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
