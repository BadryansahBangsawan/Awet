import AwetCore
import AwetUI
import SwiftUI

/// The pools, or the four templates on first use.
struct SetupListView: View {
    let flow: SetupFlow
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let setups = flow.setups.setups
        Group {
            if setups.isEmpty {
                SetupFirstUse(flow: flow)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(setups) { setup in SetupPoolTile(flow: flow, setup: setup, height: (roomSize.height - 12) / 2) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.pathExtension.lowercased() == "awetsetup" }
            files.forEach(flow.importFile)
            return !files.isEmpty
        }
        .roomHeader {
            PillButton(t("Setup baru"), icon: .plus, height: 36) { flow.card = .new }
            PillButton(t("Rekam yang kebuka"), icon: .disc3, look: .card, height: 36) { flow.route = .record }
            if let offer = flow.setups.offers.first {
                PillButton(offer.text, icon: .play, look: .card, height: 36) {
                    Task {
                        if await flow.setups.accept(offer.id) != nil { await flow.start(offer.setupID) }
                    }
                }
            } else if let report = flow.setups.lastReport, !report.isClean, report.setupID == flow.setups.activeID {
                PillButton(t("Ada yang belum beres"), icon: .triangleAlert, look: .card, height: 36) { flow.route = .report }
            }
        }
    }
}

/// One pool: a click changes the setup, the round button opens it or says it is done.
private struct SetupPoolTile: View {
    let flow: SetupFlow
    let setup: WorkSetup
    let height: CGFloat
    @State private var hovering = false

    var body: some View {
        let active = flow.setups.activeID == setup.id
        let apps = SetupEdit.apps(setup.items)
        Button { flow.route = .editor(setup.id) } label: {
            SetupPool(apps: apps, level: active ? 62 : 26, lifted: hovering)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 9) {
                        SetupSymbol(name: setup.symbol, color: .onTank)
                        Text(setup.name).font(.awet(20)).foregroundStyle(Color.onTank).lineLimit(1)
                    }
                    .padding(.leading, 18).padding(.trailing, 74).padding(.top, 22)
                }
                .overlay(alignment: .bottomLeading) {
                    if apps.isEmpty {
                        Text(setup.items.isEmpty ? t("Belum ada isinya") : t("%d isi", setup.items.count))
                            .font(.body13).foregroundStyle(Color.onWater).padding(14)
                    }
                }
        }
        .buttonStyle(AwetPress(radius: 16, hoverScale: 1.01))
        .accessibilityLabel(t("Ubah %@", setup.name))
        .accessibilityValue(active ? t("Lagi dipakai") : apps.map(\.name).joined(separator: ", "))
        .accessibilityAction(named: t("Geser ke depan")) { shift(-1) }
        .accessibilityAction(named: t("Geser ke belakang")) { shift(1) }
        .overlay(alignment: .topTrailing) {
            Button {
                Task { if active { await flow.finish() } else { await flow.start(setup.id) } }
            } label: {
                Icon(active ? .square : .play, size: 19, color: .onWater)
                    .frame(width: 46, height: 46)
                    .background(active ? Color.float : Color.onTank, in: Circle())
            }
            .buttonStyle(AwetPress(radius: 23, hoverScale: 1.08))
            .tip(active ? t("Selesai") : t("Buka %@", setup.name))
            .accessibilityLabel(active ? t("Selesai, %@", setup.name) : t("Buka %@", setup.name))
            .padding(14)
        }
        .frame(height: height)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(t("Buka")) { Task { await flow.start(setup.id) } }
            Button(t("Ubah")) { flow.route = .editor(setup.id) }
            Button(t("Gandakan")) { flow.setups.duplicate(setup.id) }
            Button(t("Geser ke depan")) { shift(-1) }
            Button(t("Geser ke belakang")) { shift(1) }
            Divider()
            Button(t("Hapus")) { Task { await flow.delete(setup.id) } }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            shift(press.key == .upArrow || press.key == .leftArrow ? -1 : 1)
            return .handled
        }
    }

    private func shift(_ by: Int) {
        guard let i = flow.setups.setups.firstIndex(where: { $0.id == setup.id }) else { return }
        flow.setups.move(setup.id, to: i + by)
    }
}

/// No setup yet: four ready ones from the installed apps, an empty one, or what is open now.
private struct SetupFirstUse: View {
    let flow: SetupFlow
    @State private var templates: [WorkSetup]?

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text(t("Belum ada setup")).font(.awet(20)).foregroundStyle(Color.ink)
                Text(t("Pilih contoh di bawah, atau rekam yang lagi kebuka")).font(.body13).foregroundStyle(Color.ink2)
            }
            if let templates {
                SetupTemplates(flow: flow, templates: templates)
            } else {
                Spinner(size: 28).frame(height: 210)
            }
            PillButton(t("Mulai dari kosong"), icon: .plus, look: .card) { flow.create(flow.newSetup) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { templates = await flow.setups.templates() }
    }
}

struct SetupTemplates: View {
    let flow: SetupFlow
    let templates: [WorkSetup]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(templates) { template in
                let apps = SetupEdit.apps(template.items)
                Button {
                    var made = template
                    made.name = flow.freeName(template.name)
                    flow.create(made)
                } label: {
                    VStack(spacing: 8) {
                        SetupPool(apps: apps, level: 26, logoSize: 32).frame(height: 150)
                        HStack(spacing: 7) {
                            SetupSymbol(name: template.symbol, size: 16)
                            Text(template.name).font(.value).foregroundStyle(Color.ink).lineLimit(1)
                        }
                        Text(apps.isEmpty ? t("Isi sendiri") : apps.map(\.name).joined(separator: ", "))
                            .font(.awet(12, .medium)).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                }
                .buttonStyle(AwetPress(radius: 16))
                .accessibilityLabel(t("Pakai contoh %@", template.name))
            }
        }
    }
}
