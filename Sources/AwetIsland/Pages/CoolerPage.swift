import AwetCore
import AwetUI
import SwiftUI

/// What the island's page says for a state of the cooler. No views here.
enum CoolerIslandFacts {
    struct Note: Equatable {
        var icon: IconName
        var text: String
        /// Carries the button that says the plug is pulled.
        var asksUnplugged = false
    }

    static func degrees(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))°" } ?? "–" }

    /// Why plate and dew point are not the thing to show. nil while the cooler does its work.
    static func note(link: CoolerLink, mode: CoolerMode, holds: [CoolerHold]) -> Note? {
        if holds.contains(.outOfReach) {
            return Note(icon: .triangleAlert, text: t("Nggak kejangkau, cabut dayanya"), asksUnplugged: true)
        }
        if mode == .off { return Note(icon: .power, text: t("Pendinginnya dimatiin")) }
        return switch link {
        case .connected: holds.contains(.chipUnreadable) ? Note(icon: .cpu, text: t("Suhu chip nggak kebaca, kipas aja")) : nil
        case .idle, .reconnecting: Note(icon: .bluetoothSearching, text: t("Lagi nyambungin pendinginnya"))
        case .searching: Note(icon: .bluetoothSearching, text: t("Lagi nyari"))
        case .notFound: Note(icon: .bluetooth, text: t("Pendinginnya belum nyambung"))
        case .bluetoothOff: Note(icon: .bluetooth, text: t("Bluetooth Mac lagi mati"))
        case .noPermission: Note(icon: .bluetooth, text: t("Awet belum boleh pakai Bluetooth"))
        case .guardFailed: Note(icon: .triangleAlert, text: t("Pendinginnya nggak bisa diatur"))
        }
    }
}

/// The hottest chip, plate and dew point, the Mac on its cooler, and the four modes.
struct CoolerIslandPage: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cooler: any CoolerService { model.services.cooler }
    private static let modes: [(CoolerMode, IconName)] = [(.automatic, .sparkles), (.silent, .moon), (.maximum, .snowflake), (.off, .power)]

    var body: some View {
        VStack(spacing: 12) {
            hero.frame(height: 118)
            HStack(spacing: 8) {
                ForEach(Self.modes, id: \.0) { mode, icon in button(mode, icon) }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 168, alignment: .top)
    }

    private var hero: some View {
        let chip = cooler.chip?.hottestC
        let note = CoolerIslandFacts.note(link: cooler.link, mode: cooler.mode, holds: cooler.holds)
        return ZStack(alignment: .topLeading) {
            // The lid runs on above the view; the hero cuts it off.
            CoolerRig(
                size: CGSize(width: 300, height: 160), isConnected: cooler.link == .connected,
                fanTurns: (cooler.reading?.rpm ?? 0) > 0, mayMove: !isStill && !reduceMotion)
                .frame(height: 118, alignment: .bottom)
                .frame(maxWidth: .infinity, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Text(CoolerIslandFacts.degrees(chip))
                    .font(.awet(chip == nil ? 32 : 64, .bold))
                    .tracking(-2)
                    .foregroundStyle(chip == nil ? Ink.text2 : Ink.text)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: 76, alignment: .bottom)
                    .contentTransition(.numericText())
                    .accessibilityLabel(t("Suhu chip"))
                    .accessibilityValue(CoolerIslandFacts.degrees(chip))
                if let note {
                    HStack(spacing: 8) {
                        Icon(note.icon, size: 16).foregroundStyle(Ink.text2)
                        Text(note.text).font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if note.asksUnplugged {
                            pill(t("Udah dicabut")) { cooler.confirmUnplugged() }
                        }
                    }
                    .frame(width: note.asksUnplugged ? 250 : 240, alignment: .leading)
                    .accessibilityElement(children: note.asksUnplugged ? .contain : .combine)
                } else {
                    HStack(spacing: cooler.mayBeInAC ? 12 : 18) {
                        value(.snowflake, Ink.water, t("Pelat"), CoolerIslandFacts.degrees(cooler.reading.map { Double($0.plateC) }))
                        value(.droplet, Ink.float, t("Titik embun"), CoolerIslandFacts.degrees(cooler.air.dewPointC))
                        if cooler.mayBeInAC {
                            pill(t("Ini ruang AC")) { cooler.setAir(.airConditioned, wifi: nil) }
                                .help(t("Pelatnya boleh lebih dingin. Cuma kalau AC-nya nyala."))
                        }
                    }
                }
            }
        }
        .clipped()
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.awet(13, .semibold)).foregroundStyle(Ink.onWater).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Ink.water))
        }
        .buttonStyle(PressStyle())
    }

    private func value(_ icon: IconName, _ color: Color, _ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Icon(icon, size: 16).foregroundStyle(color)
            Text(value).font(.awet(15, .semibold)).foregroundStyle(Ink.text).lineLimit(1).fixedSize()
        }
        .help("\(label) \(value)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func button(_ mode: CoolerMode, _ icon: IconName) -> some View {
        let on = cooler.mode == mode
        let name = Self.name(mode)
        return Button { cooler.setMode(mode) } label: {
            Icon(icon, size: 18)
                .foregroundStyle(on ? Ink.onWater : Ink.text)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(Capsule().fill(on ? Ink.water : Ink.tank))
        }
        .buttonStyle(PressStyle())
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    static func name(_ mode: CoolerMode) -> String {
        switch mode {
        case .automatic: t("Otomatis")
        case .silent: t("Senyap")
        case .maximum: t("Maksimal")
        case .off: t("Mati")
        }
    }
}
