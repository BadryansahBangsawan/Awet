import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// One setup: where its windows go, what it opens, when it starts and what it does to the Mac.
struct SetupEditorView: View {
    let flow: SetupFlow
    let setup: WorkSetup
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var isNaming = false
    @State private var name = ""
    @State private var isCapturing = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            layout.frame(height: max(250, roomSize.height - 274))
            shelf.frame(height: 132)
            triggers
            let active = flow.setups.activeID == setup.id
            let works = active || SetupEdit.canOpen(setup)
            PillButton(
                active ? t("Selesai") : t("Buka %@", setup.name), icon: active ? .square : .play, width: .infinity, height: 52,
                isBusy: flow.isPlanning
            ) {
                Task { if active { await flow.finish() } else { await flow.start(setup.id) } }
            }
            .disabled(!works)
            .opacity(works ? 1 : 0.45)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let new = urls.compactMap(SetupEdit.item(from:))
            flow.change(setup.id) { $0.items = SetupEdit.add(new, to: $0.items) }
            return !new.isEmpty
        }
        .roomHeader { header }
    }

    @ViewBuilder private var header: some View {
        RoundButton(.chevronLeft, label: t("Balik ke daftar"), size: 36) { flow.route = .list }
        if isNaming {
            TextField(t("Nama setup"), text: $name)
                .textFieldStyle(.plain)
                .font(.awet(16))
                .foregroundStyle(Color.ink)
                .focused($nameFocused)
                .padding(.horizontal, 14)
                .frame(width: 260, height: 34)
                .background(Color.card, in: Capsule(style: .circular))
                .onSubmit(rename)
                .onExitCommand { isNaming = false }
                .onChange(of: nameFocused) { if !nameFocused { rename() } }
                .takesKeyboard()
        } else {
            Text(setup.name).font(.awet(16)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.tail)
            RoundButton(.penLine, label: t("Ubah nama"), size: 30, look: .inset) {
                name = setup.name
                isNaming = true
            }
            RoundButton(.slidersHorizontal, label: t("Pilihan setup"), size: 30, look: .inset) { flow.card = .options }
        }
    }

    private func rename() {
        guard isNaming else { return }
        isNaming = false
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty { flow.change(setup.id) { $0.name = String(new.prefix(60)) } }
    }

    // MARK: windows

    private var layout: some View {
        let allowed = flow.setups.permissions[.accessibility] == .granted
        let connected = Set(flow.setups.surroundings.displays.map(\.id))
        // The layout made for the displays that are plugged in now, else the newest.
        let chosen =
            setup.layouts.first { !connected.isEmpty && connected.isSubset(of: Set($0.displays.map(\.id))) } ?? setup.layouts.first
        return GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.tank
                if let chosen {
                    ForEach(Array(SetupEdit.windows(chosen, in: proxy.size).enumerated()), id: \.offset) { index, window in
                        SetupWindowCell(window: window, isFirst: index == 0)
                    }
                }
                if !allowed {
                    Color.tank.opacity(0.82)
                    VStack(spacing: 18) {
                        Text(t("Letak jendela butuh izin Aksesibilitas")).font(.awet(18)).foregroundStyle(Color.onTank)
                        PillButton(t("Buka izinnya"), icon: .arrowUpRight, look: .card, height: 42) {
                            flow.setups.request(.accessibility)
                        }
                        Text(t("Yang lain tetap jalan tanpa izin ini")).font(.body13).foregroundStyle(Color.onTank2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if chosen == nil {
                    VStack(spacing: 16) {
                        Text(t("Belum ada letak jendela")).font(.awet(18)).foregroundStyle(Color.onTank)
                        Text(t("Atur jendelanya dulu, terus rekam")).font(.body13).foregroundStyle(Color.onTank2)
                        PillButton(t("Rekam letaknya"), icon: .appWindow, look: .onWater, height: 42, isBusy: isCapturing, action: capture)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .circular))
        .overlay(alignment: .bottomTrailing) {
            if allowed, chosen != nil {
                HStack(spacing: 8) {
                    RoundButton(.rotateCcw, label: t("Rekam ulang letaknya"), size: 32, look: .onWater, action: capture)
                    RoundButton(.trash2, label: t("Lupain letak jendela"), size: 32, look: .onWater) {
                        flow.change(setup.id) { $0.layouts = [] }
                    }
                }
                .padding(10)
            }
        }
        .onAppear { flow.setups.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            flow.setups.refreshPermissions()
        }
    }

    private func capture() {
        guard !isCapturing else { return }
        isCapturing = true
        Task {
            let found = await flow.setups.captureWindows(of: setup)
            isCapturing = false
            guard let found, !found.places.isEmpty else {
                flow.notice = t("Nggak ada jendela dari app di setup ini. Buka dulu appnya.")
                return
            }
            flow.change(setup.id) { setup in
                setup.layouts.removeAll { Set($0.displays.map(\.id)) == Set(found.displays.map(\.id)) }
                setup.layouts.insert(found, at: 0)
            }
        }
    }

    // MARK: items

    private var shelf: some View {
        let groups = SetupEdit.groups(setup.items)
        return ScrollView(.horizontal) {
            HStack(spacing: 9) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    tile(group, at: index)
                }
                ShelfTile(
                    "", word: groups.isEmpty ? t("Tambah atau seret ke sini") : t("Tambah"),
                    size: CGSize(width: groups.isEmpty ? 220 : 106, height: 132), objectSize: CGSize(width: 58, height: 58),
                    label: t("Tambah isi"), action: { flow.card = .add }
                ) { Vessel(solid: .plus, size: 58) }
            }
        }
        .scrollIndicators(.never)
    }

    private func tile(_ group: SetupGroup, at index: Int) -> some View {
        ShelfTile(
            group.title, word: group.detail, size: CGSize(width: 106, height: 132), objectSize: CGSize(width: 58, height: 58),
            label: [group.title, group.detail].filter { !$0.isEmpty }.joined(separator: ", "),
            action: { open(group) }
        ) { SetupObject(kind: group.kind) }
        .draggable(group.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
            move(id, to: index)
            return true
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            move(group.id, to: index + (press.key == .leftArrow ? -1 : 1))
            return .handled
        }
        .accessibilityAction(named: t("Geser ke depan")) { move(group.id, to: index - 1) }
        .accessibilityAction(named: t("Geser ke belakang")) { move(group.id, to: index + 1) }
    }

    private func open(_ group: SetupGroup) {
        if case .terminal = group.kind { flow.card = .terminal(group.id) } else { flow.card = .entries(group.id) }
    }

    private func move(_ id: UUID, to index: Int) {
        flow.change(setup.id) { $0.items = SetupEdit.move(group: id, to: index, in: $0.items) }
    }

    // MARK: triggers and Mac mode

    private var triggers: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(setup.triggers) { trigger in SetupTriggerPill(trigger: trigger) { flow.card = .trigger(trigger.id) } }
                    RoundButton(.plus, label: t("Tambah pemicu"), size: 42, look: .inset) { flow.card = .trigger(nil) }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            Button { flow.card = .mode } label: {
                HStack(spacing: 16) {
                    HStack(spacing: 7) {
                        Icon(.batteryMedium, size: 17, color: .ink2)
                        Text(setup.mode.chargeLimit.map { "\($0)%" } ?? "–").font(.awet(14))
                    }
                    Image(systemName: "cup.and.saucer").foregroundStyle(setup.mode.keepAwake == true ? Color.ink : .idle)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 8).frame(height: 42)
            }
            .buttonStyle(AwetPress(radius: 21))
            .tip(t("Mode Mac"), t("Batas cas, tetap melek, halaman island"))
            .accessibilityLabel(t("Mode Mac"))
            Button { flow.card = .kept } label: {
                HStack(spacing: 7) {
                    Icon(.lock, size: 17, color: .ink2)
                    Text("\(flow.setups.keptApps.count)").font(.awet(14)).foregroundStyle(Color.ink)
                }
                .padding(.horizontal, 8).frame(height: 42)
            }
            .buttonStyle(AwetPress(radius: 21))
            .tip(t("Jangan ditutup"), flow.setups.keptApps.map(\.name).joined(separator: ", "))
            .accessibilityLabel(t("Jangan ditutup, %d app", flow.setups.keptApps.count))
        }
        .padding(.horizontal, 6)
        .frame(height: 54)
        .background(Color.card, in: Capsule(style: .circular))
    }
}

private struct SetupWindowCell: View {
    let window: SetupEdit.Window
    let isFirst: Bool

    var body: some View {
        let frame = window.frame
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .circular).fill(isFirst ? Color.water : .onTank)
            if isFirst { RoundedRectangle(cornerRadius: 12, style: .circular).strokeBorder(Color.float, lineWidth: 2.5) }
            AppIcon(
                bundleID: window.app.bundleID, url: window.app.path.map { URL(fileURLWithPath: $0) },
                size: max(14, min(56, min(frame.width, frame.height) * 0.45)))
        }
        .frame(width: max(8, frame.width), height: max(8, frame.height))
        .offset(x: frame.minX, y: frame.minY)
        .accessibilityElement()
        .accessibilityLabel(t("Jendela %@", window.app.name))
    }
}

private struct SetupTriggerPill: View {
    let trigger: SetupTrigger
    let action: () -> Void

    private var content: (title: String, detail: String) {
        switch trigger.kind {
        case .schedule(let days, let minute): (Fmt.clock(minute: minute), SetupEdit.days(days))
        case .display(let display): (display.name, "")
        case .disk(let disk): (disk.name, "")
        case .wifi(let name): (name, "")
        }
    }

    @ViewBuilder private var icon: some View {
        switch trigger.kind {
        case .schedule: Icon(.clock, size: 17, color: .floatText)
        case .display: Icon(.monitor, size: 17, color: .floatText)
        case .disk: Icon(.hardDrive, size: 17, color: .floatText)
        case .wifi: Image(systemName: "wifi").foregroundStyle(Color.floatText)
        }
    }

    var body: some View {
        let (title, detail) = content
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                Text(title).font(.awet(14)).foregroundStyle(Color.ink).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.body13).foregroundStyle(Color.ink2).lineLimit(1) }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Color.inset, in: Capsule(style: .circular))
            .opacity(trigger.enabled ? 1 : 0.5)
        }
        .buttonStyle(AwetPress(radius: 21))
        .accessibilityLabel(t("Pemicu %@ %@", title, detail))
    }
}
