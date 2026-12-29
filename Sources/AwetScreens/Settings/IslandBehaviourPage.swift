import AwetCore
import AwetUI
import SwiftUI

/// Cara island tampil: when the island can be seen, how it opens, and what it tells by itself.
struct IslandBehaviourPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(Navigator.self) private var navigator: Navigator
    private var preferences: Preferences { services.preferences }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                if preferences.placement == .off || preferences.placement == .desktop { missing }
                card {
                    presence
                    rest
                    toggle(t("Buka pas kursor mampir"), t("Kalau mati, klik atau geser ke bawah"), \.islandOpensOnHover)
                    toggle(t("Tampil di semua layar"), t("Klik island di layar lain buat mindahin ke sana"), \.islandOnAllScreens)
                    toggle(t("Pintasan %@", SetupHotKeys.islandShortcut.label), shortcutWords, \.islandShortcut, isLast: true)
                }
                card {
                    toggle(
                        t("Kabarin lagu baru"), has(.music) ? t("Dari Spotify atau Music. Izinnya diminta di halaman Musik") : pageIsOff(.music),
                        \.islandTellsSongs, isEnabled: has(.music))
                    toggle(
                        t("Kabarin volume berubah"), has(.sound) ? t("Muncul sebentar pas volumenya diganti") : pageIsOff(.sound),
                        \.islandTellsVolume, isEnabled: has(.sound))
                    toggle(
                        t("Lirik di halaman Musik"), has(.music) ? t("Judul, artis, dan durasi lagunya dikirim ke lrclib.net") : pageIsOff(.music),
                        \.lyrics, isEnabled: has(.music), isLast: true)
                }
            }
            .frame(width: roomSize.width)
            .frame(minHeight: roomSize.height)
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Cara island tampil")) }
    }

    /// Nothing here shows without an island.
    private var missing: some View {
        HStack(spacing: 12) {
            Text(t("Island-nya lagi dimatiin.")).font(.awet(14)).foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            PillButton(t("Nyalain island"), height: 36) { preferences.placement = preferences.placement == .desktop ? .both : .island }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }

    private var presence: some View {
        let words: String =
            switch preferences.islandPresence {
            case .auto: t("Sembunyi pas ada app layar penuh")
            case .always: t("Tetap ada, juga di atas app layar penuh")
            case .hover: t("Baru muncul pas kursor mampir atau ada kabar")
            }
        return row(t("Island-nya"), words) {
            ChoiceBar(
                [.init(.auto, t("Otomatis")), .init(.always, t("Selalu tampil")), .init(.hover, t("Sembunyi"))],
                selection: Binding(get: { preferences.islandPresence }, set: { preferences.islandPresence = $0 }))
                .background(Color.inset, in: Capsule(style: .circular))
        }
    }

    private var rest: some View {
        let going = services.cooler.isKnown ? t("Timer, lagu, pendingin, atau Melek terus") : t("Timer, lagu, atau Melek terus")
        return row(t("Isinya pas ketutup"), preferences.islandRest == .live ? going : t("Sisa jatah AI yang lagi dipakai")) {
            ChoiceBar(
                [.init(IslandRest.agent, t("Jatah AI")), .init(.live, t("Yang lagi jalan"))],
                selection: Binding(get: { preferences.islandRest }, set: { preferences.islandRest = $0 }))
                .background(Color.inset, in: Capsule(style: .circular))
        }
    }

    private var shortcutWords: String {
        SetupHotKeys.shared?.isIslandRefused == true
            ? t("Ditolak macOS, kemungkinan udah dipakai yang lain") : t("Buka dan tutup island dari app mana aja")
    }

    private func has(_ page: IslandPage) -> Bool { preferences.islandPages.contains(page) }
    private func pageIsOff(_ page: IslandPage) -> String { t("Halaman %@ lagi dimatiin", IslandPagesPage.look(page).name) }

    private func toggle(
        _ title: String, _ detail: String, _ key: ReferenceWritableKeyPath<Preferences, Bool>, isEnabled: Bool = true, isLast: Bool = false
    ) -> some View {
        row(title, detail, isLast: isLast) {
            TubeSwitch(isOn: preferences[keyPath: key], label: title) { preferences[keyPath: key] = $0 }
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private func row<Control: View>(
        _ title: String, _ detail: String, isLast: Bool = false, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.awet(14)).foregroundStyle(Color.ink)
                Text(detail).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            control()
        }
        .frame(height: 54)
        .overlay(alignment: .bottom) { if !isLast { Color.hairline.frame(height: 1) } }
    }

    private func card<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(spacing: 0) { rows() }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
    }
}
