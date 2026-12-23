import AwetCore
import AwetUI
import SwiftUI

/// The left tank of "Bisa dikuras" in each of its states.
struct CleanTank: View {
    let model: CleanModel
    let stage: CleanModel.Stage
    let height: CGFloat
    @Environment(\.services) private var services: AppServices

    private var service: any CleanupService { services.cleanup }
    private var disk: DiskSpace { service.disk }
    private var freeText: String { t("%@ kosong", Fmt.bytes(free)) }

    private var free: Int64 { model.isCleaning ? model.startFree + model.drainedByMethod.freed : disk.freeBytes }

    var body: some View {
        switch stage {
        case .noAccess: freeTank(layers: [], status: [])
        // The free space stands at the water line here, so the Trash lies at the bottom.
        case .clean: freeTank(layers: [], status: []).overlay(alignment: .bottom) { trashPill.padding(.bottom, 16) }
        case .done: doneTank
        case .scanning, .ready:
            if let kind = model.opened {
                detailTank(kind)
            } else {
                mainTank.overlay(alignment: .top) { trashPill.padding(.top, 42) }
            }
        }
    }

    /// What lies in the Trash still fills this tank.
    @ViewBuilder private var trashPill: some View {
        if model.showsTrash(service) {
            let bytes = Fmt.bytes(service.trash?.bytes ?? 0)
            PillButton(bytes, icon: .trash2, look: .card, height: 32, isBusy: model.isEmptying) { model.asksTrash = true }
                .accessibilityLabel(t("Kosongin Tong Sampah, %@", bytes))
                .tip(t("Kosongin Tong Sampah"), t("Isinya masih makan tempat di disk"))
                .transition(.scale.combined(with: .opacity))
        }
    }

    /// Ticked sand per kind, minus what has already drained.
    private func layers(focus: JunkKind? = nil) -> [TankLayer] {
        var list = service.groups.map { group in
            let color: Color = focus == nil || focus == group.kind ? group.kind.sand : .waterBack
            return TankLayer(id: group.kind.rawValue, percent: disk.percent(max(0, model.sand(group))), color: color)
        }
        list.append(TankLayer(id: "trash", percent: disk.percent(model.drainedByMethod.trashed), color: .sand2))
        return list
    }

    private var selectedBytes: Int64 {
        model.isCleaning
            ? model.askedItems.bytes - model.drained.values.reduce(0, +)
            : model.selected(in: service.groups).bytes
    }

    private var level: Double { disk.percent(disk.totalBytes - free) }

    private var mainTank: some View {
        SideTank(
            height: height, level: level, layers: layers(), caption: freeText, icon: .brushCleaning,
            busy: stage == .scanning, bytes: max(0, selectedBytes), label: t("Tandon disk"),
            spoken: t("%@, %@ dicentang", freeText, Fmt.bytes(max(0, selectedBytes))))
    }

    private func detailTank(_ kind: JunkKind) -> some View {
        let bytes = service.groups.first { $0.kind == kind }.map { model.selected(in: $0).bytes } ?? 0
        return SideTank(
            height: height, level: level, layers: layers(focus: kind), caption: freeText, label: t("Tandon disk"),
            spoken: t("%@, %@ dicentang", freeText, Fmt.bytes(bytes))
        )
        .overlay(alignment: .topLeading) {
            HStack(spacing: 9) {
                Icon(kind.icon, size: 24, color: .onWater)
                Text(Fmt.bytes(bytes)).font(.awet(20)).foregroundStyle(Color.onWater)
            }
            .frame(width: SideTank.width, height: 28)
            .offset(y: height - 140)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func freeTank(layers: [TankLayer], status: [TankStatus]) -> some View {
        let size = Fmt.size(disk.freeBytes)
        return Tank(
            level: disk.usedPercent, label: t("Tandon disk"),
            number: TankNumber(size.value, unit: t("%@ kosong", size.unit), size: 54), status: status, layers: layers
        )
        .frame(width: SideTank.width, height: height)
    }

    private var doneTank: some View {
        let trashed = model.report?.trashedBytes ?? 0
        return freeTank(
            layers: [TankLayer(id: "trash", percent: disk.percent(model.report?.trashedOnThisDisk ?? 0), color: .sand2)],
            status: trashed > 0 ? [TankStatus(.trash2, Fmt.bytes(trashed))] : []
        )
        .overlay(alignment: .top) {
            HStack {
                if let count = model.report?.result.failures.count, count > 0 {
                    RoundButton(.shieldAlert, label: t("%lld nggak kehapus", count), size: 28) {
                        model.failures = model.report?.result.failures ?? []
                    }
                }
                Spacer()
                RoundButton(.check, label: t("Beres"), detail: t("Balik ke daftar dan cari lagi"), size: 28) {
                    model.finish()
                    Task { await service.scan() }
                }
            }
            .padding(10)
        }
    }
}
