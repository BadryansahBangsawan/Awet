import AwetCore
import AwetUI
import SwiftUI

/// The one line about what holds or what is missing, on a dark card, with the button that mends it.
struct CoolerPill: View {
    let note: CoolerFacts.Note
    @Environment(\.services) private var services: AppServices

    private var button: (String, () -> Void)? {
        let cooler = services.cooler
        if note.asksLocation { return (t("Izinkan"), { cooler.requestLocationPermission() }) }
        if note.asksSearch { return (t("Cari lagi"), { cooler.search() }) }
        if note.asksUnplugged { return (t("Udah dicabut"), { cooler.confirmUnplugged() }) }
        if note.asksAC { return (t("Ini ruang AC"), { cooler.setAir(.airConditioned, wifi: nil) }) }
        return nil
    }

    var body: some View {
        HStack(spacing: 8) {
            Icon(note.icon, size: 15, color: .onWater)
            Text(note.text).font(.awet(13)).lineLimit(1).fixedSize()
            if let (title, action) = button {
                Button(action: action) {
                    Text(title).font(.awet(12, .bold)).foregroundStyle(Color.onTank)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(Color.onWater, in: Capsule(style: .circular))
                }
                .buttonStyle(AwetPress(radius: 11))
                .help(note.asksAC ? t("Pelatnya boleh lebih dingin. Cuma kalau AC-nya nyala.") : "")
            }
        }
        .foregroundStyle(Color.onWater)
        .padding(.leading, 12)
        .padding(.trailing, button == nil ? 12 : 3)
        .frame(height: 28)
        .background(Color.water, in: Capsule(style: .circular))
    }
}
