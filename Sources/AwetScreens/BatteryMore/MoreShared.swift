import AwetCore
import AwetUI
import SwiftUI

extension PlaceKind {
    var vessel: VesselKind {
        switch self {
        case .home: .house
        case .work: .briefcaseBusiness
        case .travel: .plane
        case .pin: .mapPin
        }
    }
    var icon: IconName {
        switch self {
        case .home: .house
        case .work: .briefcaseBusiness
        case .travel: .plane
        case .pin: .mapPin
        }
    }
    var title: String {
        switch self {
        case .home: t("Rumah")
        case .work: t("Kantor")
        case .travel: t("Berangkat")
        case .pin: t("Tempat lain")
        }
    }
}

/// Day names, Monday first, as rules count them.
enum Weekdays {
    static var short: [String] { [t("Sen"), t("Sel"), t("Rab"), t("Kam"), t("Jum"), t("Sab"), t("Min")] }
    static var long: [String] { [t("Senin"), t("Selasa"), t("Rabu"), t("Kamis"), t("Jumat"), t("Sabtu"), t("Minggu")] }

    static func items() -> [ChoiceBar<Int>.Item] {
        zip(short, long).enumerated().map { ChoiceBar<Int>.Item($0.offset + 1, $0.element.0, label: $0.element.1) }
    }

    /// "Tiap hari", "Sen–Jum" or "Sel, Kam".
    static func summary(_ days: Set<Int>) -> String {
        let sorted = days.sorted().filter { (1...7).contains($0) }
        guard let first = sorted.first, let last = sorted.last else { return t("Belum ada hari") }
        if sorted.count == 7 { return t("Tiap hari") }
        if sorted.count > 2, last - first == sorted.count - 1 { return "\(short[first - 1])–\(short[last - 1])" }
        return sorted.map { short[$0 - 1] }.joined(separator: ", ")
    }
}

extension ChargeRule {
    var timeText: String { "\(Fmt.clock(minute: startMinute))–\(Fmt.clock(minute: endMinute))" }
}

/// A Mac without a battery, or the moment before the first reading.
struct BatteryMissing: View {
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

/// What stands between a setting and the battery, at the bottom of a page: a failed action, or no permission.
struct BatteryNotice: View {
    let battery: any BatteryService
    @State private var closed: String?
    @State private var isBusy = false

    var body: some View {
        let needsHelper: Bool = battery.status?.phase == .helperMissing
        let error: String? = battery.lastError == closed ? nil : battery.lastError
        ZStack {
            if let error {
                bar(error) { RoundButton(.x, label: t("Tutup"), size: 26, look: .primary) { closed = error } }
            } else if needsHelper {
                bar(t("Belum bisa nahan cas. Pasang izin baterai dulu.")) {
                    PillButton(t("Pasang"), look: .inset, height: 30, isBusy: isBusy) {
                        isBusy = true
                        Task {
                            await battery.installHelper()
                            isBusy = false
                        }
                    }
                }
            }
        }
        .motion(Motion.card, value: error)
        .motion(Motion.card, value: needsHelper)
    }

    private func bar<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 10) {
            Icon(.triangleAlert, size: 18, color: .primaryIcon)
            Text(text).font(.body13).foregroundStyle(Color.onPrimary).lineLimit(2)
            action()
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Color.primaryFill, in: RoundedRectangle(cornerRadius: 20, style: .circular))
        .padding(10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
