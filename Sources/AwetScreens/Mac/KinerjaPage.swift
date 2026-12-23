import AwetCore
import AwetUI
import SwiftUI

/// Kinerja: processor and memory tanks, the hungriest apps, what starts with the Mac, snapshots.
struct KinerjaPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var model = KinerjaModel()
    @State private var asksDelete = false
    @State private var isOnScreen = false

    private var system: any SystemService { services.system }

    var body: some View {
        let upper: CGFloat = roomSize.height - 224
        let tank: CGFloat = ((roomSize.width - 244) / 2).rounded(.down)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                processorTank.frame(width: tank, height: upper)
                memoryTank.frame(width: tank, height: upper)
                HungryApps(processes: system.topProcesses, total: system.vitals?.memoryTotalBytes ?? 0, loaded: model.loadedProcesses)
                    .frame(width: 220, height: upper)
            }
            startupRow.frame(width: roomSize.width, height: 212)
        }
        .notice($model.notice)
        .modalCard(isPresented: $asksDelete, width: 312) {
            ConfirmCard(
                icon: .trash2, title: t("Hapus %@ snapshot?", Fmt.number(Double(system.snapshotCount))),
                detail: t("Dihapus permanen, nggak bisa dibalikin. macOS bakal bikin yang baru lagi sendiri."),
                button: t("Hapus"), cancel: { asksDelete = false },
                confirm: {
                    asksDelete = false
                    Task { await model.deleteSnapshots(system) }
                })
        }
        .onAppear {
            isOnScreen = true
            model.start(system)
        }
        .onDisappear {
            isOnScreen = false
            model.stop()
        }
        .onWindowVisibility { visible in
            if visible && isOnScreen { model.start(system) } else { model.stop() }
        }
        .task { await model.load(system) }
        .onLookAgain { _ in await model.load(system) }
        .onChange(of: system.vitals) {
            model.absorb(system.vitals)
            Task { await model.refreshProcessesIfDue(system) }
        }
    }

    private var processorTank: some View {
        let vitals = system.vitals
        let percent: String = vitals.map { Fmt.number(($0.cpu * 100).rounded()) } ?? "–"
        return Tank(
            level: model.processorLevel ?? KinerjaModel.settled(KinerjaModel.processor(vitals), from: nil), label: t("Prosesor"), spoken: vitals == nil ? t("Lagi dibaca") : "\(percent)%",
            number: TankNumber(percent, unit: "%", size: 62))
            .overlay(alignment: .top) { TankName(icon: .cpu, name: t("Prosesor")) }
    }

    private var memoryTank: some View {
        let vitals = system.vitals
        let scale = MemoryScale(total: vitals?.memoryTotalBytes ?? 0)
        let used = vitals.map { scale.size($0.memoryUsedBytes) }
        let total: String = vitals.map { t("Dari %@", scale.total($0.memoryTotalBytes)) } ?? t("Memori")
        return Tank(
            level: model.memoryLevel ?? KinerjaModel.settled(KinerjaModel.memory(vitals), from: nil), label: t("Memori"),
            spoken: vitals.map { t("%@ dipakai dari %@", scale.text($0.memoryUsedBytes), scale.text($0.memoryTotalBytes)) } ?? t("Lagi dibaca"),
            number: TankNumber(used?.value ?? "–", unit: used?.unit ?? "", size: 62))
            .overlay(alignment: .top) { TankName(icon: .memoryStick, name: total) }
    }

    private var startupRow: some View {
        HStack(alignment: .top, spacing: 12) {
            LoginRow(model: model, width: roomSize.width - 140)
            SnapshotTile(count: system.snapshotCount, isDeleting: model.isDeleting) { asksDelete = true }
        }
    }
}

private struct TankName: View {
    let icon: IconName
    let name: String
    var body: some View {
        HStack(spacing: 8) {
            Icon(icon, size: 20, color: .onTank)
            Text(name).font(.awet(14)).foregroundStyle(Color.onTank).lineLimit(1)
        }
        .padding(.top, 15)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The four apps that hold the most memory, each floating in a jar.
private struct HungryApps: View {
    let processes: [ProcessUse]
    let total: Int64
    let loaded: Bool

    var body: some View {
        let top: [ProcessUse] = Array(processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(4))
        if top.isEmpty {
            VStack(spacing: 10) {
                if loaded {
                    Vessel(.toples, size: 88, level: 0)
                    Text(t("Belum ada datanya")).font(.note).foregroundStyle(Color.ink2)
                } else {
                    Spinner()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let scale = MemoryScale(total: total)
            let largest: Int64 = top.first?.memoryBytes ?? 0
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([0, 2], id: \.self) { start in
                    GridRow {
                        ForEach(start..<start + 2, id: \.self) { i in
                            if i < top.count { jar(top[i], scale: scale, largest: largest) } else { Color.clear.frame(width: 106, height: 146) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func jar(_ process: ProcessUse, scale: MemoryScale, largest: Int64) -> some View {
        let memory: String = scale.text(process.memoryBytes)
        return ShelfTile(
            memory, size: CGSize(width: 106, height: 146), objectSize: CGSize(width: 88, height: 88),
            label: "\(process.name), \(memory)", hint: t("Prosesor %@%", Fmt.number((process.cpu * 100).rounded()))
        ) {
            Jar(bundleID: process.bundleID, url: process.bundleURL, size: 88, level: KinerjaModel.jarLevel(process.memoryBytes, largest: largest))
        }
        .tip("\(process.name), \(memory)", t("Prosesor %@%", Fmt.number((process.cpu * 100).rounded())))
    }
}

/// Login items with their switches. More than fit: the row scrolls and gets two arrows.
private struct LoginRow: View {
    let model: KinerjaModel
    let width: CGFloat
    @Environment(\.services) private var services: AppServices
    @Environment(\.isStill) private var isStill: Bool
    @State private var first = 0

    private static let step: CGFloat = 139

    var body: some View {
        let items: [LoginItem] = services.system.loginItems
        let fits = max(1, Int((width + 12) / Self.step))
        Group {
            if items.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(items) { item in tile(item).id(item.id) }
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if first > 0 { arrow(.chevronLeft, t("Sebelumnya")) { scroll(proxy, items, to: first - fits, fits) } }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if first + fits < items.count {
                            arrow(.chevronRight, t("Berikutnya")) { scroll(proxy, items, to: first + fits, fits) }
                        }
                    }
                }
            }
        }
        .frame(width: width, height: 212, alignment: .topLeading)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if model.loadedLoginItems {
                Vessel(.power, size: 84, level: 0)
                Text(t("Nggak ada app yang nyala bareng Mac")).font(.note).foregroundStyle(Color.ink2)
            } else {
                Spinner()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scroll(_ proxy: ScrollViewProxy, _ items: [LoginItem], to index: Int, _ fits: Int) {
        first = max(0, min(items.count - fits, index))
        withAnimation(isStill ? nil : Motion.slide) { proxy.scrollTo(items[first].id, anchor: .leading) }
    }

    private func arrow(_ icon: IconName, _ label: String, action: @escaping () -> Void) -> some View {
        RoundButton(icon, label: label, size: 28, action: action)
            .padding(.bottom, 30)
    }

    private func tile(_ item: LoginItem) -> some View {
        let hint: String = item.canToggle
            ? (item.enabled ? t("Nyala bareng Mac") : t("Nggak nyala bareng Mac"))
            : t("Cuma bisa diubah di Setelan Mac, bagian Item Login")
        return ShelfTile(
            "", size: CGSize(width: 127, height: 212), objectSize: CGSize(width: 84, height: 84), cornerAt: .tube,
            label: item.name, hint: hint
        ) {
            Jar(bundleID: item.bundleID, size: 84, level: item.enabled ? 70 : 12)
        } corner: {
            TubeSwitch(isOn: item.enabled, label: t("%@ nyala bareng Mac", item.name)) { on in
                Task { await model.setLoginItem(item, enabled: on, services.system) }
            }
            .disabled(!item.canToggle || model.togglingItems.contains(item.id))
        }
        .tip(item.name, hint)
    }
}

private struct SnapshotTile: View {
    let count: Int
    let isDeleting: Bool
    let delete: () -> Void

    var body: some View {
        ShelfTile(
            Fmt.number(Double(count)), word: t("Snapshot"), size: CGSize(width: 128, height: 212),
            objectSize: CGSize(width: 90, height: 90), label: t("%@ snapshot lokal", Fmt.number(Double(count))),
            hint: t("Salinan sementara yang dibuat Time Machine di disk ini")
        ) {
            Vessel(.history, size: 90, level: count > 0 ? 46 : 0, color: .sand2)
        } corner: {
            if isDeleting {
                Spinner(size: 17)
            } else if count > 0 {
                Button(action: delete) {
                    Icon(.trash2, size: 17).foregroundStyle(Color.ink).padding(6).contentShape(Rectangle())
                }
                .buttonStyle(AwetPress(radius: 8, hoverScale: 1.14))
                .tip(t("Hapus snapshot"))
                .padding(-6)
            }
        }
    }
}
