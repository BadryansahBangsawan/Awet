import AwetCore
import AwetUI
import SwiftUI

/// Setelan: every setting is an object on a shelf.
struct SettingsHome: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.settingsHooks) private var injectedHooks: (any SettingsHooks)?
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var model = SettingsModel()
    @State private var asksAppearance = false
    @State private var asksNotices = false
    /// The setting a search result pointed at, ringed for a moment.
    @State private var spotlight: SettingsRoute.Tile?

    private var hooks: any SettingsHooks { injectedHooks ?? SystemSettingsHooks.shared }
    private var preferences: Preferences { services.preferences }
    private var tileWidth: CGFloat { ((roomSize.width - 48) / 5).rounded(.down) }

    /// The three rows breathe in a taller window.
    private var rowSpacing: CGFloat { min(48, max(12, (roomSize.height - 524) / 2 + 12)) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: 12), count: 5), spacing: rowSpacing) {
                looks
                behaviour
                about
            }
            .frame(width: roomSize.width, alignment: .leading)
            .frame(minHeight: roomSize.height)
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .notice($model.notice)
        .modalCard(isPresented: $asksAppearance, width: 312) { appearanceCard }
        .modalCard(isPresented: $asksNotices, width: 312) { NoticeCard(preferences: preferences) { asksNotices = false } }
        .roomHeader { AwetPill() }
        .onAppear {
            model.readLogin(hooks)
            services.cleanup.refreshDiskAccess()
            takeRequest()
        }
        .onChange(of: navigator.request) { takeRequest() }
        .task(id: spotlight) {
            guard spotlight != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { spotlight = nil }
        }
        .onReturnToApp {
            model.readLogin(hooks)
            services.cleanup.refreshDiskAccess()
        }
    }

    private func open(_ page: String) { navigator.open(.settings, page: page) }

    private func takeRequest() {
        guard let tile = navigator.request.flatMap(SettingsRoute.init)?.tile else { return }
        navigator.request = nil
        if tile == .appearance {
            asksAppearance = true
        } else {
            spotlight = tile
            AccessibilityNotification.Announcement(Self.name(tile)).post()
        }
    }

    private static func name(_ tile: SettingsRoute.Tile) -> String {
        switch tile {
        case .launch: t("Nyala otomatis")
        case .notifications: t("Notifikasi")
        case .sounds: t("Suara")
        case .appearance: t("Tampilan")
        case .diskAccess: t("Akses disk")
        }
    }

    private func ring(_ tile: SettingsRoute.Tile) -> some View {
        RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular)
            .strokeBorder(Color.float, lineWidth: 2)
            .opacity(spotlight == tile ? 1 : 0)
            .motion(Motion.snap, value: spotlight)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var looks: some View {
        let mascot = preferences.mascotID
        let name: String = MascotSheet.cached(mascot)?.info.name ?? mascot
        tile(name, word: t("Maskot"), object: 82, hint: t("Pilih maskot, ukuran, dan tempatnya"), action: { open("mascot") }) {
            MascotCoin(id: mascot)
        }
        let pages = preferences.islandPages.intersection(IslandPage.available).count
        tile(Fmt.number(Double(pages)), word: t("Halaman island"), hint: t("Pilih halaman yang muncul di island"), action: { open("island") }) {
            Vessel(.appWindow, size: 75, level: pages > 0 ? 88 : 0)
        }
        switchTile(
            t("Nyala otomatis"), kind: .power, isOn: model.opensAtLogin, label: t("Awet nyala bareng Mac")
        ) { model.setLogin($0, hooks) }
        .overlay { ring(.launch) }
        scheduleTile
        // The tube is the master switch; the bell opens the list of what may interrupt.
        tile(
            t("Notifikasi"), hint: t("Klik lonceng buat pilih apa aja"), label: t("Pilih notifikasi"), tube: true,
            action: { asksNotices = true }
        ) {
            Vessel(.bell, size: 75, level: preferences.notifications ? 84 : 0)
        } corner: {
            TubeSwitch(isOn: preferences.notifications, label: t("Notifikasi")) { preferences.notifications = $0 }
        }
        .overlay { ring(.notifications) }
    }

    private var scheduleTile: some View {
        let schedule = services.cleanup.schedule
        return tile(
            SettingsText.schedule(schedule), word: t("Kuras"), hint: t("Atur hari dan jam kuras otomatis"), tube: true,
            action: { open("schedule") }
        ) {
            Vessel(.calendarClock, size: 75, level: schedule.enabled ? 84 : 0, color: .sand2)
        } corner: {
            TubeSwitch(isOn: schedule.enabled, label: t("Kuras otomatis")) { on in
                var next = schedule
                next.enabled = on
                services.cleanup.setSchedule(next)
            }
        }
    }

    @ViewBuilder private var behaviour: some View {
        switchTile(t("Suara"), kind: .volume2, isOn: preferences.sounds, label: t("Suara")) { preferences.sounds = $0 }
            .overlay { ring(.sounds) }
        let language: String = SettingsText.language(preferences.language ?? L10n.code)
        tile(language, hint: t("Bahasa Awet"), label: t("Bahasa: %@", language), action: { open("language") }) {
            Vessel(solid: .languages, size: 75)
        }
        let look = SettingsText.appearance(preferences.appearance)
        tile(look, hint: t("Terang, gelap, atau ikut Mac"), label: t("Tampilan: %@", look), action: { asksAppearance = true }) {
            Vessel(solid: .sunMoon, size: 75)
        }
        let access = services.cleanup.hasDiskAccess
        tile(
            t("Akses disk"), hint: access ? t("Udah diizinkan") : t("Klik buat buka Setelan Mac"),
            label: access ? t("Akses disk, udah diizinkan") : t("Akses disk, belum diizinkan"),
            action: { services.cleanup.openDiskAccessSettings() }
        ) {
            Vessel(.hardDrive, size: 75, level: access ? 88 : 20, color: access ? .water : .float)
        } corner: {
            if access { Icon(.check, size: 18, color: .waterText) }
        }
        .overlay { ring(.diskAccess) }
        batteryTile
    }

    private var batteryTile: some View {
        let phase = services.battery.status?.phase
        let installed: Bool = phase != nil && phase != .helperMissing && phase != .unsupported
        let missing: Bool = phase == .helperMissing
        return tile(
            t("Izin baterai"), hint: installed ? t("Udah dipasang") : t("Buat nyetop ngecas di batas kamu"),
            label: installed ? t("Izin baterai, udah dipasang") : t("Izin baterai, belum dipasang"),
            action: { open("battery") }
        ) {
            Vessel(.plugZap, size: 75, level: installed ? 88 : missing ? 20 : 0, color: missing ? .float : .water)
        } corner: {
            if installed { Icon(.check, size: 18, color: .waterText) }
        }
    }

    @ViewBuilder private var about: some View {
        let excluded = services.cleanup.excludedPaths.count
        tile(Fmt.number(Double(excluded)), word: t("Dilewati"), hint: t("Folder yang nggak pernah disentuh"), action: { open("excluded") }) {
            Vessel(solid: .folderX, size: 75)
        }
        tile(Fmt.number(Double(services.cleanup.history.count)), word: t("Riwayat"), hint: t("Apa aja yang udah dikuras"), action: { open("history") }) {
            Vessel(solid: .history, size: 75)
        }
        versionTile
        tile(t("Copot Awet"), hint: t("Lihat dulu apa aja yang dihapus"), action: { open("uninstall") }) {
            Vessel(solid: .trash2, size: 75)
        }
        tile(t("Lisensi"), hint: t("Kode dan huruf dari orang lain yang dipakai Awet"), action: { open("licenses") }) {
            Vessel(solid: .scrollText, size: 75)
        }
    }

    private var versionTile: some View {
        let canCheck = services.updater.canCheck
        let next = services.updater.availableVersion
        let checked: Bool = canCheck && services.updater.lastChecked != nil
        let title: String = next.map { t("Versi %@", $0) } ?? (checked ? t("Terbaru") : t("Versi %@", services.updater.currentVersion))
        let hint: String = next != nil ? t("Ada versi baru") : canCheck ? t("Cek update Awet") : t("Lihat versi Awet")
        return tile(title, hint: hint, action: { open("update") }) {
            Vessel(solid: .refreshCw, size: 75)
        } corner: {
            if next != nil { Icon(.download, size: 18, color: .floatText) } else if checked { Icon(.check, size: 18, color: .waterText) }
        }
    }

    private var appearanceCard: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(.sunMoon, size: 22)
                Text(t("Tampilan")).font(.cardTitle)
            }
            .foregroundStyle(Color.ink)
            ChoiceBar(
                Appearance.allCases.map { .init($0, SettingsText.appearance($0)) },
                selection: Binding(get: { preferences.appearance }, set: { preferences.appearance = $0 }))
                .background(Color.inset, in: Capsule(style: .circular))
            PillButton(t("Selesai"), icon: .check, width: .infinity, height: 44) { asksAppearance = false }
        }
    }

    private func tile<Object: View, Corner: View>(
        _ title: String, word: String = "", object side: CGFloat = 75, hint: String, label: String? = nil, tube: Bool = false,
        action: (() -> Void)? = nil, @ViewBuilder content: () -> Object, @ViewBuilder corner: () -> Corner = { EmptyView() }
    ) -> some View {
        ShelfTile(
            title, word: word, size: CGSize(width: tileWidth, height: 166), objectSize: CGSize(width: side, height: side),
            cornerAt: tube ? .tube : .top, label: label, hint: hint, action: action, object: content, corner: corner)
    }

    /// The switch is the control; a click on the object is a shortcut for the pointer only.
    private func switchTile(
        _ title: String, kind: VesselKind, isOn: Bool, label: String, set: @escaping (Bool) -> Void
    ) -> some View {
        tile(title, hint: isOn ? t("Nyala") : t("Mati"), label: title, tube: true) {
            Vessel(kind, size: 75, level: isOn ? 84 : 0)
                .contentShape(Rectangle())
                .onTapGesture { set(!isOn) }
        } corner: {
            TubeSwitch(isOn: isOn, label: label, onChange: set)
        }
    }
}

/// The logo and the name, on the left of the header.
private struct AwetPill: View {
    var body: some View {
        HStack(spacing: 9) {
            RailVessel(room: .summary, level: 64, sand: 0, update: 0, slosh: 0)
                .scaleEffect(24 / 42)
                .frame(width: 24, height: 24)
            Text("Awet").font(.awet(13)).foregroundStyle(Color.onTank)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.tank, in: Capsule(style: .circular))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Awet")
        .accessibilityAddTraits(.isHeader)
    }
}
