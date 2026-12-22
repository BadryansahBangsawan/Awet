import AwetCore
import AwetUI
import SwiftUI

/// "Rekam yang lagi kebuka": choose what to keep, name it, save.
struct SetupRecordView: View {
    let flow: SetupFlow
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var recording: SetupRecording?
    @State private var left: Set<UUID> = []
    @State private var keepsWindows = true
    @State private var name = ""

    var body: some View {
        Group {
            if let recording {
                if recording.items.isEmpty {
                    StateMessage(
                        .appWindow, level: 0, title: t("Nggak ada yang kebuka"), detail: t("Buka dulu app yang mau direkam"),
                        button: t("Rekam lagi"), icon: .rotateCcw
                    ) { Task { await record() } }
                } else {
                    content(recording)
                }
            } else {
                VStack(spacing: 14) {
                    Spinner(size: 32)
                    Text(t("Lagi lihat yang kebuka")).font(.body13).foregroundStyle(Color.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await record() }
        .roomHeader {
            RoundButton(.chevronLeft, label: t("Balik ke daftar")) { flow.route = .list }
            Text(t("Rekam yang kebuka")).font(.awet(16)).foregroundStyle(Color.ink)
        }
    }

    private func record() async {
        recording = nil
        recording = await flow.setups.record(asking: true)
        if name.isEmpty { name = flow.newSetup.name }
    }

    private func content(_ recording: SetupRecording) -> some View {
        let groups = SetupEdit.groups(recording.items)
        let chosen = groups.filter { !left.contains($0.id) }
        return VStack(spacing: 12) {
            SetupPool(apps: SetupEdit.apps(chosen.flatMap(\.items)), level: 46, logoSize: 72)
                .overlay(alignment: .top) {
                    VStack(spacing: 4) {
                        Text(t("Lagi kebuka")).font(.awet(22)).foregroundStyle(Color.onTank)
                        if !recording.unreadable.isEmpty {
                            Text(t("Tab atau folder %@ nggak kebaca", recording.unreadable.map(\.name).joined(separator: ", ")))
                                .font(.body13).foregroundStyle(Color.onTank2).lineLimit(1)
                        }
                    }
                    .padding(.top, 28).padding(.horizontal, 16)
                }
                .frame(height: max(228, roomSize.height - 296))
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(groups) { group in
                        tick(group.title, group.detail, isOn: !left.contains(group.id), object: SetupObject(kind: group.kind, level: left.contains(group.id) ? 0 : 60)) {
                            if left.remove(group.id) == nil { left.insert(group.id) }
                        }
                    }
                    if recording.layout != nil {
                        tick(t("Jendela"), t("Letaknya"), isOn: keepsWindows, object: Vessel(.appWindow, size: 58, level: keepsWindows ? 80 : 0)) {
                            keepsWindows.toggle()
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(height: 150)
            HStack(spacing: 10) {
                Icon(.penLine, size: 17, color: .ink2)
                TextField(t("Nama setup"), text: $name)
                    .textFieldStyle(.plain).font(.awet(15)).foregroundStyle(Color.ink)
                    .onSubmit { save(recording) }
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
            .background(Color.card, in: Capsule(style: .circular))
            PillButton(t("Simpan setup"), icon: .check, width: .infinity, height: 52) { save(recording) }
                .disabled(chosen.isEmpty)
                .opacity(chosen.isEmpty ? 0.45 : 1)
        }
    }

    private func tick(_ title: String, _ word: String, isOn: Bool, object: some View, toggle: @escaping () -> Void) -> some View {
        ShelfTile(
            title, word: word, size: CGSize(width: 106, height: 150), objectSize: CGSize(width: 58, height: 58),
            label: [title, word].filter { !$0.isEmpty }.joined(separator: ", "),
            hint: isOn ? t("Ikut disimpan") : t("Nggak ikut"), action: toggle
        ) { object } corner: {
            TickMark(isOn: isOn)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func save(_ recording: SetupRecording) {
        let groups = SetupEdit.groups(recording.items).filter { !left.contains($0.id) }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !groups.isEmpty else { return }
        var setup = flow.newSetup
        if !trimmed.isEmpty { setup.name = String(trimmed.prefix(60)) }
        setup.items = groups.flatMap(\.items)
        if keepsWindows, var layout = recording.layout {
            let kept = SetupEdit.apps(setup.items)
            layout.places.removeAll { place in !kept.contains { $0.isSameApp(as: place.app) } }
            if !layout.places.isEmpty { setup.layouts = [layout] }
        }
        flow.create(setup)
    }
}
