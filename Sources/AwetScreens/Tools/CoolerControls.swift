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
        CoolerSegments(
            Self.modes.map { ($0.0, $0.1, name($0.0)) }, selection: cooler.mode, label: t("Mode pendingin")
        ) { cooler.setMode($0) }
    }
}

/// Words with icons in one capsule, one of them on.
struct CoolerSegments<ID: Hashable>: View {
    private let items: [(ID, IconName, String)]
    private let selection: ID?
    private let label: String
    private let choose: (ID) -> Void

    init(_ items: [(ID, IconName, String)], selection: ID?, label: String, choose: @escaping (ID) -> Void) {
        (self.items, self.selection, self.label, self.choose) = (items, selection, label, choose)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { id, icon, name in
                let on = selection == id
                Button { choose(id) } label: {
                    HStack(spacing: 8) {
                        Icon(icon, size: 16, color: on ? .primaryIcon : .ink)
                        Text(name).font(.awet(13)).foregroundStyle(on ? Color.onPrimary : .ink).lineLimit(1).fixedSize()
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
        .accessibilityLabel(label)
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

/// Ruang AC, Ikut cuaca, or let Awet choose, for the Wi-Fi the Mac is on; below them the page of all places.
struct CoolerPlaceMenu: View {
    @Binding var isOpen: Bool
    let showAll: () -> Void
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let cooler = services.cooler
        let place = cooler.currentPlace
        let chosen: CoolerPlace.Air? = place.flatMap { $0.isChosen ? $0.air : nil }
        VStack(alignment: .leading, spacing: 2) {
            Text(place?.wifi ?? t("Nyambung Wi-Fi dulu biar bisa milih"))
                .font(.awet(12, .medium)).foregroundStyle(Color.ink2).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).frame(height: 22)
            CoolerAirRows(chosen: chosen, isEnabled: place != nil) { air in
                cooler.setAir(air, wifi: nil)
                isOpen = false
            }
            if !cooler.hasLocationPermission {
                CoolerMenuRow(icon: .mapPin, name: t("Izinkan lokasi"), isOn: false) {
                    cooler.requestLocationPermission()
                    isOpen = false
                }
            }
            CoolerMenuRow(icon: .arrowRight, name: t("Semua tempat"), isOn: false, action: showAll)
            if CoolerFacts.usesWeather(place: place, air: cooler.air) {
                CoolerWeatherSource().padding(.horizontal, 10).frame(height: 26)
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
}

/// The three choices of air. Without a Wi-Fi to choose for, none is on and none can be picked.
struct CoolerAirRows: View {
    let chosen: CoolerPlace.Air?
    let isEnabled: Bool
    let choose: (CoolerPlace.Air?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CoolerMenuRow(icon: .airVent, name: t("Ruang AC"), isOn: isEnabled && chosen == .airConditioned) { choose(.airConditioned) }
            CoolerMenuRow(icon: .cloudSun, name: t("Ikut cuaca"), isOn: isEnabled && chosen == .weather) { choose(.weather) }
            CoolerMenuRow(icon: .sparkles, name: t("Otomatis"), isOn: isEnabled && chosen == nil) { choose(nil) }
        }
        .disabled(!isEnabled)
    }
}

private struct CoolerMenuRow: View {
    let icon: IconName
    let name: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Icon(icon, size: 16, color: .ink)
                Text(name).font(.awet(13)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                if isOn { Icon(.check, size: 15, color: .ink) }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(isOn ? Color.inset : .clear, in: RoundedRectangle(cornerRadius: 10, style: .circular))
        }
        .buttonStyle(AwetPress(radius: 10, hoverScale: 1.01))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The name and link the licence of the weather data asks for.
struct CoolerWeatherSource: View {
    var body: some View {
        if let site = URL(string: "https://open-meteo.com/") {
            Link(destination: site) {
                Text(t("Data cuaca: Open-Meteo")).font(.awet(12, .medium)).underline().foregroundStyle(Color.waterText)
            }
        }
    }
}
