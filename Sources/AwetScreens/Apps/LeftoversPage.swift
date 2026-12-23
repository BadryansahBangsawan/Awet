import AwetCore
import AwetUI
import SwiftUI

/// What removed apps left behind. They float as ghosts until thrown away.
struct LeftoversPage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let model = AppsModel.of(services.apps)
        LeftoversContent(model: model, leftovers: model.leftovers)
    }
}

private struct LeftoversContent: View {
    let model: AppsModel
    let leftovers: LeftoversModel

    @State private var asks = false
    @State private var shownGroup: OrphanGroup?
    @State private var ghosts = GhostScene()
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool

    /// Three columns as drawn; more only when there is a lot to show and room for it.
    private var columns: Int {
        leftovers.all.count <= 5 ? 3 : max(3, Int((roomSize.width - 232 - 12 + 13) / 151))
    }

    private var tileHeight: CGFloat {
        leftovers.all.count <= 5 ? max(255, ((roomSize.height - 13) / 2).rounded(.down)) : 255
    }

    var body: some View {
        content
            .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
            .appsPage(model)
            .task {
                ghosts.isStill = isStill
                await leftovers.scan()
                ghosts.greet()
            }
            .onLookAgain { _ in await leftovers.scan() }
            .onChange(of: isStill) { ghosts.isStill = isStill }
            .onDisappear { ghosts.settle() }
            .modalCard(isPresented: $asks, width: 330) {
                AppsQuestion(
                    title: t("Buang sisa %ld app?", leftovers.chosen.count), detail: question, button: t("Buang"),
                    icon: .trash2,
                    confirm: {
                        asks = false
                        ghosts.release(from: releasePoints)
                        Task { await leftovers.removeChosen() }
                    },
                    cancel: { asks = false })
            }
            .modalCard(isPresented: Binding(get: { shownGroup != nil }, set: { if !$0 { shownGroup = nil } }), width: 440) {
                if let group = shownGroup {
                    PathList(
                        title: group.name, detail: "", rows: group.leftovers.flatMap(\.paths).map { ($0, "") },
                        reveal: services.spaceMap.reveal, close: { shownGroup = nil })
                }
            }
    }

    private var question: String {
        let base = t(
            "%@ dipindah ke Tong Sampah, masih bisa diambil lagi dari Finder.", Fmt.bytes(leftovers.chosenBytes))
        let jobs = leftovers.chosen.contains { $0.leftovers.contains { $0.layer == .root } }
        return jobs ? base + " " + t("Layanan latarnya dimatiin dulu.") : base
    }

    @ViewBuilder private var content: some View {
        switch model.service.orphans {
        case .idle, .loading:
            AppsWaiting(title: t("Lagi nyari sisa app"))
        case .failed(let reason):
            StateMessage.failed(reason) { Task { await leftovers.scan(again: true) } }
        case .ready:
            if leftovers.all.isEmpty, leftovers.isScanning {
                AppsWaiting(title: t("Lagi nyari sisa app"))
            } else if leftovers.all.isEmpty {
                StateMessage(
                    .sparkles, level: 88, title: t("Nggak ada sisa app"), detail: doneDetail, button: t("Cari lagi"),
                    icon: .rotateCcw
                ) {
                    leftovers.dismissResult()
                    Task { await leftovers.scan(again: true) }
                }
                .overlay { GhostLayer(scene: ghosts) }
            } else {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    tank.frame(width: 232, height: roomSize.height)
                    grid.frame(width: roomSize.width - 244, height: roomSize.height)
                }
                .overlay { GhostLayer(scene: ghosts) }
            }
        }
    }

    private var doneDetail: String {
        guard let result = leftovers.result, result.trashedBytes + result.freedBytes > 0 else { return "" }
        return t("%@ udah dipindah ke Tong Sampah", Fmt.bytes(result.trashedBytes + result.freedBytes))
    }

    // MARK: Tank

    private var tank: some View {
        let bytes = leftovers.chosenBytes
        let number = Fmt.size(bytes)
        let colors: [Color] = [.sand1, .sand2, .sand3]
        let layers = leftovers.sand.enumerated().map { TankLayer(id: "s\($0)", percent: $1.share * 50, color: colors[$0]) }
        let height = roomSize.height
        let level: Double = leftovers.chosen.isEmpty ? 0 : 62
        return Tank(
            level: level, label: t("Sisa app yang dipilih"), spoken: Fmt.bytes(bytes),
            number: TankNumber(
                bytes == 0 ? "0" : number.value, unit: bytes == 0 ? "GB" : number.unit, size: 54, unitSize: 18,
                place: .fixed(height - 31)),
            layers: layers, action: { ghosts.greet() })
            .overlay(alignment: .top) {
                Icon(.ghost, size: 34, color: bytes == 0 ? .onTank : .onWater)
                    .offset(y: height - 122 + ghosts.bob)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) { failureNote }
    }

    @ViewBuilder private var failureNote: some View {
        if let result = leftovers.result, let first = result.failures.first {
            VStack(spacing: 8) {
                Text(t("%ld nggak bisa dibuang: %@", result.failures.count, first.reason))
                    .font(.note).foregroundStyle(Color.onTank).multilineTextAlignment(.center).lineLimit(5)
                PillButton(t("Oke"), look: .card, height: 30) { leftovers.dismissResult() }
            }
            .padding(16)
        }
    }

    // MARK: Grid

    private var cellWidth: CGFloat {
        ((roomSize.width - 244 - CGFloat(columns - 1) * 13) / CGFloat(columns)).rounded(.down)
    }

    private var heroFirst: Bool { leftovers.all.count > columns * 2 - 1 }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: 13), count: columns), spacing: 13) {
                if heroFirst { hero }
                ForEach(leftovers.all) { group in tile(group) }
                if !heroFirst { hero }
            }
            .motion(Motion.card, value: leftovers.all.map(\.id))
        }
        .scrollIndicators(.never)
    }

    private var hero: some View {
        HeroTile(
            leftovers.isRemoving ? t("Lagi dibuang") : leftovers.chosen.isEmpty ? t("Pilih dulu") : t("Buang"),
            icon: .trash2, size: CGSize(width: cellWidth, height: tileHeight), isBusy: leftovers.isRemoving
        ) { asks = true }
            .disabled(leftovers.chosen.isEmpty)
    }

    private func tile(_ group: OrphanGroup) -> some View {
        let ticked = leftovers.isTicked(group)
        let kinds = Set(group.leftovers.map(\.kind))
        let count = group.leftovers.reduce(0) { $0 + max(1, $1.count) }
        let value = group.bytes > 0 ? Fmt.bytes(group.bytes) : Fmt.number(Double(count))
        let biggest = max(1, leftovers.all.map(\.bytes).max() ?? 1)
        let paths = group.leftovers.flatMap(\.paths)
        return ShelfTile(
            value, word: group.name, titleColor: ticked ? .ink : .ink2, size: CGSize(width: cellWidth, height: tileHeight),
            objectSize: CGSize(width: 120, height: 120), label: "\(group.name), \(value)",
            hint: ticked ? t("Ikut dibuang") : t("Ditinggal"), action: { leftovers.toggle(group) }
        ) {
            if kinds == [.systemExtension] {
                Vessel(.fingerprintPattern, size: 120, level: 30, color: .sand2)
            } else if kinds == [.background] {
                Vessel(.power, size: 120, level: 6, color: .sand1)
            } else {
                LeftoverJar(bundleID: group.bundleID, level: 14 + 60 * Double(group.bytes) / Double(biggest))
            }
        } corner: {
            TickMark(isOn: ticked)
        } footer: {
            if paths.count > 1 {
                PillButton(t("%ld lokasi", paths.count), icon: .folderOpen, look: .card, height: 28) { shownGroup = group }
            }
        }
        .accessibilityAddTraits(ticked ? .isSelected : [])
        .contextMenu {
            if !paths.isEmpty { Button(t("Lihat lokasinya")) { shownGroup = group } }
        }
    }

    /// Where the ghosts of the ticked tiles leave from.
    private var releasePoints: [CGPoint] {
        leftovers.all.enumerated().compactMap { index, group in
            guard leftovers.isTicked(group) else { return nil }
            let slot = index + (heroFirst ? 1 : 0)
            guard slot / columns < 2 else { return nil }
            let x = 244 + CGFloat(slot % columns) * (cellWidth + 13) + cellWidth / 2
            return CGPoint(x: x, y: 90 + CGFloat(slot / columns) * (tileHeight + 13))
        }
    }
}
