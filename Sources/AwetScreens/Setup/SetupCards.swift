import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// The card that is open over the room.
struct SetupCardView: View {
    let flow: SetupFlow
    let card: SetupFlow.Card

    var body: some View {
        let setup: WorkSetup? = if case .editor(let id) = flow.route { flow.setup(id) } else { nil }
        switch card {
        case .new: SetupNewCard(flow: flow)
        case .kept: SetupKeptCard(flow: flow)
        case .options: if let setup { SetupOptionsCard(flow: flow, setup: setup) }
        case .mode: if let setup { SetupModeCard(flow: flow, setup: setup) }
        case .add: if let setup { SetupAddCard(flow: flow, setup: setup) }
        case .entries(let id): if let setup { SetupEntriesCard(flow: flow, setup: setup, groupID: id) }
        case .terminal(let id): if let setup { SetupTerminalCard(flow: flow, setup: setup, groupID: id) }
        case .trigger(let id): if let setup { SetupTriggerCard(flow: flow, setup: setup, triggerID: id) }
        case .fix(let id):
            if let report = flow.setups.lastReport, let failed = report.items.first(where: { $0.id == id }),
                let current = flow.setup(report.setupID)?.items.first(where: { $0.id == id })
            {
                SetupFixCard(flow: flow, setupID: report.setupID, item: current, outcome: failed.outcome)
            }
        }
    }
}

private struct CardTitle: View {
    let text: String
    var body: some View { Text(text).font(.awet(20)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center) }
}

/// Batal and Simpan, as every card of the design ends.
private struct CardButtons: View {
    let flow: SetupFlow
    var canSave = true
    let save: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            PillButton(t("Batal"), look: .inset, width: 130, height: 48) { flow.card = nil }
            PillButton(t("Simpan"), icon: .check, width: .infinity, height: 48, action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.45)
        }
    }
}

private struct RowButton<Leading: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder let leading: Leading
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                leading.frame(width: 24)
                Text(title).font(.awet(14)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                Text(detail).font(.body13).foregroundStyle(Color.ink2).lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: 16, style: .circular))
        }
        .buttonStyle(AwetPress(radius: 16, hoverScale: 1.01))
    }
}

private struct SetupNewCard: View {
    let flow: SetupFlow
    @State private var templates: [WorkSetup] = []

    var body: some View {
        VStack(spacing: 10) {
            CardTitle(text: t("Setup baru"))
            ForEach(templates) { template in
                RowButton(
                    title: template.name, detail: SetupEdit.apps(template.items).map(\.name).joined(separator: ", "),
                    leading: { SetupSymbol(name: template.symbol, size: 18) }
                ) {
                    var made = template
                    made.name = flow.freeName(template.name)
                    flow.create(made)
                }
            }
            RowButton(title: t("Kosong"), leading: { Icon(.plus, size: 18) }) { flow.create(flow.newSetup) }
            RowButton(title: t("Dari file setup"), leading: { Icon(.fileText, size: 18) }) {
                Task {
                    if let url = await SetupPanels.files(folders: false, many: false).first { flow.importFile(url) }
                }
            }
        }
        .task { templates = await flow.setups.templates() }
    }
}

private struct SetupAddCard: View {
    let flow: SetupFlow
    let setup: WorkSetup
    @State private var address = ""
    @State private var isBad = false

    var body: some View {
        VStack(spacing: 10) {
            CardTitle(text: t("Tambah ke %@", setup.name))
            RowButton(title: t("App"), leading: { Icon(.appWindow, size: 18) }) { pick { await SetupPanels.apps() } }
            RowButton(title: t("File"), leading: { Icon(.fileText, size: 18) }) { pick { await SetupPanels.files(folders: false) } }
            RowButton(title: t("Folder"), leading: { Icon(.folder, size: 18) }) { pick { await SetupPanels.files(folders: true) } }
            RowButton(title: t("Perintah terminal"), leading: { Icon(.terminal, size: 18) }) { flow.card = .terminal(nil) }
            HStack(spacing: 10) {
                Icon(.externalLink, size: 18, color: .ink2)
                TextField(t("Alamat web, lalu Return"), text: $address)
                    .textFieldStyle(.plain).font(.awet(14)).foregroundStyle(Color.ink)
                    .onSubmit(addWeb)
            }
            .padding(.horizontal, 16).frame(height: 46)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: 16, style: .circular))
            if isBad { Text(t("Alamat webnya nggak valid")).font(.awet(12, .medium)).foregroundStyle(Color.floatText) }
            Text(t("Bisa juga diseret langsung ke halamannya")).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
        }
    }

    private func pick(_ urls: @escaping () async -> [URL]) {
        Task {
            let new = await urls().compactMap(SetupEdit.item(from:))
            guard !new.isEmpty else { return }
            flow.change(setup.id) { $0.items = SetupEdit.add(new, to: $0.items) }
            flow.card = nil
        }
    }

    private func addWeb() {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" "), text.contains(".") || text.hasPrefix("localhost"),
            !text.contains("://") || text.hasPrefix("http://") || text.hasPrefix("https://")
        else {
            isBad = true
            return
        }
        flow.change(setup.id) { $0.items = SetupEdit.add([SetupItem(.website(address: text, browser: nil))], to: $0.items) }
        flow.card = nil
    }
}

/// What one tile holds, with a way to take each out and to move the tile.
private struct SetupEntriesCard: View {
    let flow: SetupFlow
    let setup: WorkSetup
    let groupID: UUID

    var body: some View {
        let groups = SetupEdit.groups(setup.items)
        if let index = groups.firstIndex(where: { $0.id == groupID }) {
            let group = groups[index]
            VStack(spacing: 12) {
                SetupObject(kind: group.kind, size: 72)
                CardTitle(text: group.title)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(group.items) { item in
                            HStack(spacing: 10) {
                                Text(item.title).font(.body13).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                                    .help(SetupSwitchCard.words(item))
                                Spacer(minLength: 0)
                                RoundButton(.x, label: t("Keluarin %@", item.title), size: 28, look: .card) {
                                    flow.change(setup.id) { $0.items.removeAll { $0.id == item.id } }
                                    if group.items.count == 1 { flow.card = nil }
                                }
                            }
                            .padding(.horizontal, 14).frame(height: 40)
                            .background(Color.inset, in: RoundedRectangle(cornerRadius: 14, style: .circular))
                        }
                    }
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    RoundButton(.chevronLeft, label: t("Geser ke depan"), size: 44, look: .inset) { move(index - 1) }
                    RoundButton(.chevronRight, label: t("Geser ke belakang"), size: 44, look: .inset) { move(index + 1) }
                    PillButton(t("Beres"), icon: .check, width: .infinity, height: 44) { flow.card = nil }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func move(_ index: Int) {
        // The tile is named by its first item, which stays the first.
        flow.change(setup.id) { $0.items = SetupEdit.move(group: groupID, to: index, in: $0.items) }
    }
}

private struct SetupTerminalCard: View {
    private struct Line: Identifiable {
        let id = UUID()
        var text: String
    }

    let flow: SetupFlow
    let setup: WorkSetup
    let groupID: UUID?
    @State private var lines: [Line] = []
    @State private var folder: String?
    @State private var terminal: AppReference?
    @State private var ids: [UUID] = []
    @FocusState private var focused: UUID?

    var body: some View {
        VStack(spacing: 14) {
            SetupObject(kind: .terminal(folder: nil, terminal: nil), size: 64)
            RowButton(title: folder ?? t("Folder rumah"), leading: { Icon(.folder, size: 17, color: .ink2) }) {
                Task {
                    if let url = await SetupPanels.files(folders: true, many: false).first {
                        folder = (url.path as NSString).abbreviatingWithTildeInPath
                    }
                }
            }
            .help(folder ?? "")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach($lines) { $line in
                        HStack(spacing: 10) {
                            Icon(.chevronRight, size: 16, color: .float)
                            TextField(t("Perintah"), text: $line.text, prompt: Text(t("Perintah")).foregroundColor(.onTank2))
                                .textFieldStyle(.plain).labelsHidden()
                                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.onTank)
                                .focused($focused, equals: line.id)
                                .onSubmit(save)
                            Button { lines.removeAll { $0.id == line.id } } label: { Icon(.x, size: 15, color: .onTank2) }
                                .buttonStyle(AwetPress(radius: 8))
                                .accessibilityLabel(t("Keluarin perintah"))
                        }
                    }
                    Button {
                        let line = Line(text: "")
                        lines.append(line)
                        focused = line.id
                    } label: {
                        HStack(spacing: 10) {
                            Icon(.plus, size: 16, color: .onTank2)
                            Text(t("Tambah perintah")).font(.awet(14, .medium)).foregroundStyle(Color.onTank2)
                        }
                    }
                    .buttonStyle(AwetPress(radius: 8))
                }
                .padding(16)
            }
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.tank, in: RoundedRectangle(cornerRadius: 16, style: .circular))
            CardButtons(flow: flow, canSave: groupID != nil || lines.contains { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }, save: save)
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard let group = SetupEdit.groups(setup.items).first(where: { $0.id == groupID }),
            case .terminal(let folder, let terminal) = group.kind
        else {
            lines = [Line(text: "")]
            focused = lines.first?.id
            return
        }
        (self.folder, self.terminal, ids) = (folder, terminal, group.items.map(\.id))
        lines = group.items.compactMap { if case .command(let text, _, _) = $0.content { Line(text: text) } else { nil } }
    }

    private func save() {
        flow.change(setup.id) {
            $0.items = SetupEdit.commands(lines.map(\.text), folder: folder, terminal: terminal, replacing: ids, in: $0.items)
        }
        flow.card = nil
    }
}

private struct SetupTriggerCard: View {
    private enum Kind: Hashable { case time, device, wifi }

    let flow: SetupFlow
    let setup: WorkSetup
    let triggerID: UUID?
    @State private var kind = Kind.time
    @State private var minute = 540
    @State private var days: Set<Int> = [1, 2, 3, 4, 5]
    @State private var display: DisplayReference?
    @State private var disk: DiskReference?
    @State private var network = ""
    @State private var start = SetupTrigger.Start.offer
    @State private var mayClose = false
    @State private var enabled = true

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                tab(.time, .clock, t("Jam"))
                tab(.device, .laptop, t("Perangkat"))
                tab(.wifi, .circle, t("Wi-Fi"))
            }
            switch kind {
            case .time: time
            case .device: devices
            case .wifi: wifi
            }
            HStack(spacing: 4) {
                choice(.offer, t("Tawarin dulu"))
                choice(.atOnce, t("Langsung buka"))
            }
            .padding(5)
            .background(Color.inset, in: Capsule(style: .circular))
            .motion(Motion.slide, value: start)
            if start == .atOnce, setup.closesOthers {
                HStack(spacing: 12) {
                    Text(t("Boleh nutup app lain tanpa nanya dulu")).font(.body13).foregroundStyle(Color.ink)
                    Tick(isOn: mayClose, label: t("Boleh nutup app lain tanpa nanya dulu")) { mayClose = $0 }
                }
            }
            if triggerID != nil {
                HStack(spacing: 10) {
                    Tick(isOn: enabled, label: t("Pemicu nyala")) { enabled = $0 }
                    Text(t("Nyala")).font(.body13).foregroundStyle(Color.ink)
                    Spacer()
                    PillButton(t("Hapus pemicu"), icon: .trash2, look: .inset, height: 34) {
                        flow.change(setup.id) { $0.triggers.removeAll { $0.id == triggerID } }
                        flow.card = nil
                    }
                }
            }
            CardButtons(flow: flow, canSave: made != nil, save: save)
        }
        .onAppear(perform: load)
    }

    private func tab(_ value: Kind, _ icon: VesselKind, _ title: String) -> some View {
        Button { kind = value } label: {
            VStack(spacing: 4) {
                Vessel(value == .wifi ? .circle : icon, size: 56, level: kind == value ? 88 : 0)
                    .overlay { if value == .wifi { Image(systemName: "wifi").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.ink) } }
                Shelf(color: kind == value ? .ink : .idle).frame(width: 96)
                Text(title).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
            }
        }
        .buttonStyle(AwetPress(radius: 12))
        .accessibilityLabel(title)
        .accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    private var time: some View {
        VStack(spacing: 12) {
            Text(Fmt.clock(minute: minute)).font(.awet(64)).foregroundStyle(Color.ink).contentTransition(.numericText())
                .focusable()
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                    switch press.key {
                    case .upArrow: shift(15)
                    case .downArrow: shift(-15)
                    case .rightArrow: shift(60)
                    default: shift(-60)
                    }
                    return .handled
                }
                .accessibilityLabel(t("Jam"))
                .accessibilityValue(Fmt.clock(minute: minute))
                .accessibilityAdjustableAction { shift($0 == .increment ? 15 : -15) }
            HStack(spacing: 8) {
                RoundButton(.minus, label: t("Mundur 15 menit"), size: 30, look: .inset) { shift(-15) }
                RoundButton(.plus, label: t("Maju 15 menit"), size: 30, look: .inset) { shift(15) }
            }
            HStack(spacing: 2) {
                ForEach(Array(SetupEdit.dayNames.enumerated()), id: \.offset) { index, name in
                    let on = days.contains(index + 1)
                    Button {
                        if days.remove(index + 1) == nil { days.insert(index + 1) }
                    } label: {
                        Text(name).font(.awet(13)).foregroundStyle(on ? Color.onPrimary : .ink)
                            .frame(width: 46, height: 32)
                            .background(on ? Color.primaryFill : .clear, in: Capsule(style: .circular))
                    }
                    .buttonStyle(AwetPress(radius: 16))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func choice(_ value: SetupTrigger.Start, _ title: String) -> some View {
        let on = start == value
        return Button { start = value } label: {
            Text(title).font(.awet(14)).foregroundStyle(on ? Color.ink : .ink2)
                .frame(maxWidth: .infinity).frame(height: 42)
                .background(on ? Color.card : .clear, in: Capsule(style: .circular))
        }
        .buttonStyle(AwetPress(radius: 21))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func shift(_ by: Int) { minute = ((minute + by) % 1440 + 1440) % 1440 }

    private var devices: some View {
        var displays = flow.setups.surroundings.displays
        var disks = flow.setups.surroundings.disks
        // A device that is saved but unplugged stays on the list.
        if let display, !displays.contains(display) { displays.append(display) }
        if let disk, !disks.contains(disk) { disks.append(disk) }
        return VStack(spacing: 8) {
            if displays.isEmpty, disks.isEmpty {
                Text(t("Colok dulu monitor atau disknya")).font(.body13).foregroundStyle(Color.ink2).frame(height: 90)
            }
            ForEach(displays) { item in
                device(.monitor, item.name, isOn: display == item) { (display, disk) = (item, nil) }
            }
            ForEach(disks) { item in
                device(.hardDrive, item.name, isOn: disk == item) { (display, disk) = (nil, item) }
            }
        }
    }

    private func device(_ icon: IconName, _ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        RowButton(title: name, detail: isOn ? t("Dipilih") : "", leading: { Icon(isOn ? .check : icon, size: 17) }, action: action)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var wifi: some View {
        let state = flow.setups.permissions[.location] ?? .notAsked
        return VStack(spacing: 10) {
            if state != .granted {
                Text(
                    state == .denied
                        ? t("Izin Lokasi ditolak, jadi nama Wi-Fi nggak kebaca.")
                        : t("macOS cuma ngasih tahu nama Wi-Fi kalau Awet punya izin Lokasi.")
                )
                .font(.body13).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
                PillButton(state == .denied ? t("Buka Pengaturan") : t("Kasih izin Lokasi"), icon: .arrowUpRight, look: .inset) {
                    flow.setups.request(.location)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "wifi").foregroundStyle(Color.ink2)
                TextField(t("Nama Wi-Fi"), text: $network).textFieldStyle(.plain).font(.awet(15)).foregroundStyle(Color.ink)
            }
            .padding(.horizontal, 16).frame(height: 46)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: 16, style: .circular))
            if let current = flow.setups.surroundings.wifi, current != network {
                PillButton(t("Pakai %@", current), look: .inset, height: 32) { network = current }
            }
        }
        .onAppear { flow.setups.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            flow.setups.refreshPermissions()
        }
    }

    private var made: SetupTrigger.Kind? {
        switch kind {
        case .time: days.isEmpty ? nil : .schedule(days: days, minute: minute)
        case .device: display.map(SetupTrigger.Kind.display) ?? disk.map(SetupTrigger.Kind.disk)
        case .wifi:
            network.trimmingCharacters(in: .whitespaces).isEmpty ? nil : .wifi(name: network.trimmingCharacters(in: .whitespaces))
        }
    }

    private func load() {
        mayClose = setup.automaticMayClose
        guard let trigger = setup.triggers.first(where: { $0.id == triggerID }) else { return }
        (start, enabled) = (trigger.start, trigger.enabled)
        switch trigger.kind {
        case .schedule(let d, let m): (kind, days, minute) = (.time, d, m)
        case .display(let d): (kind, display) = (.device, d)
        case .disk(let d): (kind, disk) = (.device, d)
        case .wifi(let name): (kind, network) = (.wifi, name)
        }
    }

    private func save() {
        guard let made else { return }
        flow.change(setup.id) { setup in
            let trigger = SetupTrigger(id: triggerID ?? UUID(), kind: made, start: start, enabled: enabled)
            if let i = setup.triggers.firstIndex(where: { $0.id == trigger.id }) { setup.triggers[i] = trigger } else { setup.triggers.append(trigger) }
            if start == .atOnce { setup.automaticMayClose = mayClose }
        }
        flow.card = nil
    }
}

private struct SetupModeCard: View {
    let flow: SetupFlow
    let setup: WorkSetup
    @Environment(\.services) private var services: AppServices

    var body: some View {
        VStack(spacing: 14) {
            CardTitle(text: t("Mode Mac"))
            Text(t("Dipasang pas setup dibuka, dibalikin pas Selesai")).font(.body13).foregroundStyle(Color.ink2)
            VStack(spacing: 8) {
                Text(t("Batas cas")).font(.awet(14)).foregroundStyle(Color.ink)
                ChoiceBar(
                    [.init(0, t("Biarin"))] + [60, 70, 80, 90, 100].map { .init($0, "\($0)%") },
                    selection: Binding(
                        get: { setup.mode.chargeLimit ?? 0 },
                        set: { value in flow.change(setup.id) { $0.mode.chargeLimit = value == 0 ? nil : value } }))
            }
            HStack {
                Text(t("Mac tetap melek")).font(.awet(14)).foregroundStyle(Color.ink)
                Spacer()
                TubeSwitch(isOn: setup.mode.keepAwake == true, label: t("Mac tetap melek")) { on in
                    flow.change(setup.id) { $0.mode.keepAwake = on ? true : nil }
                }
            }
            .padding(.horizontal, 16)
            HStack {
                Text(t("Atur halaman island")).font(.awet(14)).foregroundStyle(Color.ink)
                Spacer()
                TubeSwitch(isOn: setup.mode.islandPages != nil, label: t("Atur halaman island")) { on in
                    let now = flow.islandPagesNow
                    flow.change(setup.id) { $0.mode.islandPages = on ? now : nil }
                }
            }
            .padding(.horizontal, 16)
            if let pages = setup.mode.islandPages {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(IslandPage.offered(coolerKnown: services.cooler.isKnown)) { page in
                            let on = pages.contains(page)
                            Button {
                                flow.change(setup.id) { setup in
                                    if on { setup.mode.islandPages?.remove(page) } else { setup.mode.islandPages?.insert(page) }
                                }
                            } label: {
                                Text(IslandPagesPage.look(page).name).font(.tab).lineLimit(1)
                                    .foregroundStyle(on ? Color.onPrimary : .ink)
                                    .frame(maxWidth: .infinity).frame(height: 28)
                                    .background(on ? Color.primaryFill : .inset, in: Capsule(style: .circular))
                            }
                            .buttonStyle(AwetPress(radius: 14))
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .frame(height: 130)
            }
            PillButton(t("Beres"), icon: .check, width: .infinity, height: 44) { flow.card = nil }
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct SetupKeptCard: View {
    let flow: SetupFlow

    var body: some View {
        VStack(spacing: 12) {
            CardTitle(text: t("Jangan ditutup"))
            Text(t("Berlaku buat semua setup. Finder, Awet, dan app menu bar selalu aman.")).font(.body13).foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(flow.setups.keptApps) { app in
                        HStack(spacing: 10) {
                            AppIcon(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: 26)
                            Text(app.name).font(.body13).foregroundStyle(Color.ink).lineLimit(1)
                            Spacer(minLength: 0)
                            RoundButton(.x, label: t("Keluarin %@", app.name), size: 28, look: .card) {
                                flow.setups.setKeptApps(flow.setups.keptApps.filter { $0.bundleID != app.bundleID })
                            }
                        }
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(Color.inset, in: RoundedRectangle(cornerRadius: 14, style: .circular))
                    }
                }
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                PillButton(t("Tambah app"), icon: .plus, look: .inset, width: .infinity, height: 44) {
                    Task {
                        var apps = flow.setups.keptApps
                        for app in await SetupPanels.apps().compactMap(SetupEdit.app(at:)) where !apps.contains(where: { $0.isSameApp(as: app) }) {
                            apps.append(app)
                        }
                        flow.setups.setKeptApps(apps)
                    }
                }
                PillButton(t("Beres"), icon: .check, width: .infinity, height: 44) { flow.card = nil }
            }
        }
    }
}

/// Name aside: symbol, how it switches, the shortcut, copy, export, delete.
private struct SetupOptionsCard: View {
    let flow: SetupFlow
    let setup: WorkSetup
    @State private var monitor: Any?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            CardTitle(text: setup.name)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 6), spacing: 8) {
                ForEach(SetupSymbol.choices, id: \.self) { symbol in
                    let on = setup.symbol == symbol
                    Button { flow.change(setup.id) { $0.symbol = symbol } } label: {
                        SetupSymbol(name: symbol, size: 20, color: on ? .onPrimary : .ink)
                            .frame(width: 40, height: 40)
                            .background(on ? Color.primaryFill : .inset, in: Circle())
                    }
                    .buttonStyle(AwetPress(radius: 20))
                    .accessibilityLabel(SetupSymbol.title(symbol))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            toggle(t("Tutup app yang nggak ada di sini"), setup.closesOthers) { $0.closesOthers = $1 }
            if setup.closesOthers { toggle(t("Tunjukin dulu sebelum nutup"), setup.asksBefore) { $0.asksBefore = $1 } }
            shortcut
            HStack(spacing: 8) {
                PillButton(t("Gandakan"), icon: .copy, look: .inset, width: .infinity, height: 40) {
                    if let copy = flow.setups.duplicate(setup.id) { flow.route = .editor(copy.id) }
                    flow.card = nil
                }
                PillButton(t("Ekspor"), icon: .arrowUpToLine, look: .inset, width: .infinity, height: 40) {
                    Task {
                        if let url = await SetupPanels.save(name: setup.name) { flow.export(setup.id, to: url) }
                        flow.card = nil
                    }
                }
                PillButton(t("Hapus"), icon: .trash2, look: .inset, width: .infinity, height: 40) { Task { await flow.delete(setup.id) } }
            }
            PillButton(t("Beres"), icon: .check, width: .infinity, height: 44) { flow.card = nil }
        }
        .onDisappear(perform: stop)
    }

    private func toggle(_ title: String, _ isOn: Bool, _ set: @escaping (inout WorkSetup, Bool) -> Void) -> some View {
        HStack {
            Text(title).font(.body13).foregroundStyle(Color.ink)
            Spacer()
            TubeSwitch(isOn: isOn, label: title) { on in flow.change(setup.id) { set(&$0, on) } }
        }
        .padding(.horizontal, 8)
    }

    private var shortcut: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(t("Pintasan")).font(.body13).foregroundStyle(Color.ink)
                Spacer()
                PillButton(
                    monitor != nil ? t("Tekan tombolnya…") : setup.shortcut?.label ?? t("Rekam pintasan"), look: .inset, height: 34
                ) { monitor == nil ? record() : stop() }
                if setup.shortcut != nil {
                    RoundButton(.x, label: t("Lepas pintasan"), size: 28, look: .inset) {
                        problem = nil
                        flow.change(setup.id) { $0.shortcut = nil }
                    }
                }
            }
            .padding(.horizontal, 8)
            let refused = SetupHotKeys.shared?.refused.contains(setup.id) == true
            if let text = problem ?? (refused ? t("macOS nolak pintasan ini, mungkin dipakai app lain.") : nil) {
                Text(text).font(.awet(12, .medium)).foregroundStyle(Color.floatText).multilineTextAlignment(.center)
            }
        }
    }

    private func record() {
        problem = nil
        SetupHotKeys.shared?.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let (code, flags, characters) = (event.keyCode, event.modifierFlags, event.charactersIgnoringModifiers ?? "")
            MainActor.assumeIsolated { take(code, flags, characters) }
            return nil
        }
    }

    private func take(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String) {
        // Escape leaves the old shortcut.
        guard code != 53 else { return stop() }
        guard let new = SetupHotKeys.shortcut(keyCode: code, flags: flags, characters: characters) else {
            problem = t("Pakai bareng ⌘, ⌥, atau ⌃.")
            return
        }
        if let why = SetupEdit.conflict(new, for: setup.id, setups: flow.setups.setups, system: SetupHotKeys.systemShortcuts) {
            problem = why
            return
        }
        problem = nil
        flow.change(setup.id) { $0.shortcut = new }
        stop()
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        SetupHotKeys.shared?.resume()
    }
}
