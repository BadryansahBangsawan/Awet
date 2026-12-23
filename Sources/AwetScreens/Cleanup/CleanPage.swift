import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// "Bisa dikuras": the tank of the disk and what can leave it.
struct CleanPage: View {
    let model: CleanModel
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var grains = GrainField()
    @State private var shakes: [JunkKind: Int] = [:]

    private var service: any CleanupService { services.cleanup }
    private var stage: CleanModel.Stage {
        CleanModel.stage(of: service, hasReport: model.report != nil && model.opened == nil, isCleaning: model.isCleaning)
    }
    private var column: CGSize { CGSize(width: roomSize.width - SideTank.width - Metrics.gap, height: roomSize.height) }

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gap) {
            CleanTank(model: model, stage: stage, height: roomSize.height)
            right.frame(width: column.width, height: column.height, alignment: .topLeading)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .overlay { GrainLayer(field: grains) }
        .background { rescanShortcut }
        .modifier(CleanDialogs(model: model))
        .modifier(ProjectFolderDialogs(model: model))
        .task { await start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await start() }
        }
        .onChange(of: service.groups) {
            model.follow(service.groups)
            model.openWanted(service.groups)
        }
        .onChange(of: navigator.request) { takeRequest() }
        .onChange(of: model.drainCount) { pour() }
        .onChange(of: isStill) { model.stagger = isStill ? .zero : .milliseconds(160) }
        .onAppear {
            model.stagger = isStill ? .zero : .milliseconds(160)
            takeRequest()
        }
    }

    private func start() async {
        service.refreshDiskAccess()
        guard service.hasDiskAccess, service.lastScan == nil, !service.isScanning, model.report == nil else { return }
        await service.scan()
    }

    private var rescanShortcut: some View {
        KeyShortcut(key: KeyboardShortcut("r")) { Task { await rescan() } }
    }

    private func takeRequest() {
        guard let kind = CleanModel.kind(requested: navigator.request) else { return }
        navigator.request = nil
        if !model.want(kind, service.groups) { shakes[kind, default: 0] += 1 }
    }

    private func rescan() async {
        guard !service.isScanning, !model.isCleaning else { return }
        model.finish()
        await service.scan()
    }

    @ViewBuilder private var right: some View {
        switch stage {
        case .noAccess:
            BigState(
                object: Vessel(.lock, size: 185, level: 20, color: .float), title: t("Butuh akses disk"),
                detail: t("File kamu nggak dikirim ke mana-mana"), button: services.diskNeedsReopen ? t("Buka ulang Awet") : t("Buka Setelan Mac"),
                icon: services.diskNeedsReopen ? .refreshCw : .arrowUpRight
            ) { Task { await services.askDisk(); await start() } }
        case .clean:
            BigState(
                object: Vessel(.sparkles, size: 185, level: 88), title: t("Udah bersih"), button: t("Cari lagi"), icon: .refreshCw
            ) { Task { await rescan() } }
        case .done:
            CleanDone(model: model, area: column) { Task { await rescan() } }
        case .scanning, .ready:
            if let kind = model.opened, let group = service.groups.first(where: { $0.kind == kind }) {
                CleanDetail(model: model, group: group, area: column)
            } else {
                CleanGrid(model: model, area: column, shakes: shakes, send: send, rescan: { Task { await rescan() } })
            }
        }
    }

    // MARK: Sand

    private var rightX: CGFloat { SideTank.width + Metrics.gap }

    private func objectCentre(_ kind: JunkKind) -> CGPoint {
        let grid = CleanGrid.layout(column)
        let origin = grid.origin(JunkKind.allCases.firstIndex(of: kind) ?? 0)
        return CGPoint(x: rightX + origin.x + grid.tile.width / 2, y: origin.y + ShelfLine.y(grid.tile.height))
    }

    private var sandSurface: CGPoint {
        let bytes = service.groups.reduce(0) { $0 + model.sand($1) }
        let level = service.disk.percent(bytes) * Double(roomSize.height - 36) / 100
        return CGPoint(x: SideTank.width / 2, y: roomSize.height - level - 6)
    }

    /// A ticked share arcs into the tank, an unticked one back to its object.
    private func send(_ kind: JunkKind, _ into: Bool) {
        let object = objectCentre(kind)
        let from = CGPoint(x: object.x, y: object.y - 30)
        grains.send(from: into ? from : sandSurface, to: into ? sandSurface : from, color: kind.sand)
    }

    private func pour() {
        guard let kind = model.lastDrained else { return }
        shakes[kind, default: 0] += 1
        let bottom = objectCentre(kind)
        grains.pour(at: CGPoint(x: bottom.x, y: bottom.y + 2), width: 50, color: kind.sand)
    }
}

enum ShelfLine {
    /// Where the shelf of a tile sits, the same rule as `ShelfTile`.
    static func y(_ height: CGFloat) -> CGFloat {
        height < 150 ? height - 48 : height < 200 ? ((height + 46) / 2).rounded()
            : height < 300 ? ((height + 60) / 2).rounded() : ((height + 95) / 2).rounded()
    }
}
