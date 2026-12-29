import AwetCore
import AwetUI
import SwiftUI

/// No cooler to show: why, the one thing to do, and for a cooler that is not found, what to check.
struct CoolerAbsent: View {
    let screen: CoolerFacts.Screen
    let size: CGSize
    @Environment(\.services) private var services: AppServices

    /// It was running when the connection was lost.
    private var mayRun: Bool { services.cooler.holds.contains(.outOfReach) }
    /// "Switch it on" is no advice for a cooler that has to be unplugged.
    private var hasTips: Bool { !mayRun && (screen == .notFound || screen == .searching) }

    var body: some View {
        let card = CGSize(width: size.width, height: hasTips ? size.height - 274 : size.height)
        VStack(alignment: .leading, spacing: 14) {
            CoolerCard(size: card, isConnected: false) {
                VStack(alignment: .leading, spacing: 26) {
                    Text(title).font(.awet(32, .bold)).foregroundStyle(Color.onTank).lineSpacing(0)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 340, alignment: .leading)
                    action
                    if mayRun { warning }
                }
                .offset(x: 32, y: 44)
            }
            if hasTips { tips.frame(width: size.width, height: 260, alignment: .top) }
        }
    }

    private var title: String {
        switch screen {
        case .bluetoothOff: t("Bluetooth Mac lagi mati")
        case .noPermission: t("Awet belum boleh pakai Bluetooth")
        case .guardFailed: t("Pendinginnya nggak bisa diatur")
        default: t("Pendinginnya belum nyambung")
        }
    }

    @ViewBuilder private var action: some View {
        let cooler = services.cooler
        switch screen {
        case .notFound: CoolerButton(t("Cari lagi"), icon: .bluetoothSearching) { cooler.search() }
        case .searching: CoolerButton(t("Lagi nyari"), icon: .bluetoothSearching, isBusy: true) {}
        case .bluetoothOff: CoolerButton(t("Buka setelan Bluetooth"), icon: .bluetooth) { cooler.openBluetoothSettings() }
        case .noPermission: CoolerButton(t("Buka izin Bluetooth"), icon: .bluetooth) { cooler.openBluetoothSettings() }
        case .guardFailed: CoolerButton(t("Coba lagi"), icon: .rotateCcw) { cooler.search() }
        case .page: EmptyView()
        }
    }

    /// Nobody can turn it off from here.
    private var warning: some View {
        HStack(spacing: 8) {
            Icon(.triangleAlert, size: 18, color: .float)
            Text(t("Nggak kejangkau, cabut dayanya kalau masih dingin")).font(.awet(14)).foregroundStyle(Color.onTank)
                .fixedSize(horizontal: false, vertical: true)
            Button { services.cooler.confirmUnplugged() } label: {
                Text(t("Udah dicabut")).font(.awet(13, .bold)).foregroundStyle(Color.onWater).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Color.water, in: Capsule(style: .circular))
            }
            .buttonStyle(AwetPress(radius: 16))
        }
        .frame(width: 340, alignment: .leading)
    }

    private var tips: some View {
        HStack(alignment: .top, spacing: 12) {
            tip(.plugZap, t("Adaptor 45 W ke atas"), t("Kurang dari itu, dinginnya lemah"))
            tip(.power, t("Nyalain pendinginnya"), t("Tahan tombolnya sampai lampu nyala"))
            tip(.smartphone, t("Tutup app di HP"), t("Dia cuma bisa nyambung ke satu alat"))
        }
        .padding(.top, 24)
    }

    private func tip(_ icon: IconName, _ title: String, _ detail: String) -> some View {
        let width: CGFloat = ((size.width - 24) / 3).rounded(.down)
        return VStack(spacing: 0) {
            Icon(icon, size: 44, color: .onWater)
                .frame(width: 100, height: 100)
                .background(Color.water, in: Circle())
                .padding(.bottom, 8)
            Shelf().frame(width: width)
            Text(title).font(.awet(15)).foregroundStyle(Color.ink).padding(.top, 10).lineLimit(1)
            Text(detail).font(.awet(12, .medium)).foregroundStyle(Color.ink2).padding(.top, 3).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

/// The orange button on the dark card.
private struct CoolerButton: View {
    let title: String
    let icon: IconName
    var isBusy = false
    let action: () -> Void

    init(_ title: String, icon: IconName, isBusy: Bool = false, action: @escaping () -> Void) {
        (self.title, self.icon, self.isBusy, self.action) = (title, icon, isBusy, action)
    }

    var body: some View {
        Button { if !isBusy { action() } } label: {
            HStack(spacing: 10) {
                if isBusy { Spinner(size: 18, color: .onWater) } else { Icon(icon, size: 18, color: .onWater) }
                Text(title).font(.awet(14)).foregroundStyle(Color.onWater).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(Color.float, in: Capsule(style: .circular))
        }
        .buttonStyle(AwetPress(radius: 20))
    }
}
