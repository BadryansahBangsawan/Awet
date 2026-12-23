import AwetCore
import AwetUI
import SwiftUI

/// Junk size only. Choosing and deleting happens in the main window.
struct CleaningPage: View {
    let model: IslandModel
    private var cleanup: any CleanupService { model.services.cleanup }

    var body: some View {
        let junk = JunkTotal(cleanup), face = CleaningFace(cleanup, now: model.now())
        HStack(spacing: 20) {
            DropVessel(size: 96, level: level(junk))
            VStack(alignment: .leading, spacing: 4) {
                Text(face.title).font(.awet(face.action != .diskAccess && junk.bytes > 0 ? 34 : 20, .semibold))
                    .foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(face.detail).font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(2)
            }
            Spacer(minLength: 0)
            action(face.action)
        }
        .padding(.horizontal, 8)
        .frame(height: 124)
    }

    private func level(_ junk: JunkTotal) -> Double {
        let here = junk.items.filter { !$0.isOnOtherDisk }.reduce(0) { $0 + $1.bytes }
        guard junk.bytes > 0 else { return 0 }
        let used = max(1, cleanup.disk.totalBytes - cleanup.disk.freeBytes)
        return min(0.95, max(0.12, Double(here) / Double(used) * 2))
    }

    @ViewBuilder
    private func action(_ action: CleaningFace.Action) -> some View {
        switch action {
        case .stop: IconButton(icon: .x, tip: t("Berhenti nyari"), size: 44) { cleanup.cancelScan() }
        case .check: PillButton(title: t("Cek sekarang")) { Task { await cleanup.scan() } }
        case .diskAccess:
            PillButton(title: model.services.diskNeedsReopen ? t("Buka ulang Awet") : t("Akses disk")) {
                Task { await model.services.askDisk() }
            }
        case .open: IconButton(icon: .arrowUpRight, tip: t("Buka Bersihkan"), size: 44, prominent: true) { model.leave(for: "cleanup") }
        }
    }
}

/// The words of the cleaning page and what its button does.
@MainActor
struct CleaningFace {
    enum Action { case stop, check, diskAccess, open }
    let title: String
    let detail: String
    let action: Action

    init(_ cleanup: any CleanupService, now: Date) {
        let junk = JunkTotal(cleanup)
        let isBusy = cleanup.isScanning || cleanup.isCleaning
        // A check without disk access finds nothing, so none is offered.
        let isLocked = !isBusy && !cleanup.hasDiskAccess
        title =
            if cleanup.isCleaning { t("Lagi dikuras...") }
            else if cleanup.isScanning { junk.bytes > 0 ? Fmt.bytes(junk.bytes) : t("Lagi dicari...") }
            else if isLocked { t("Butuh akses disk") }
            else if !junk.isKnown { t("Belum dicek") }
            else { junk.bytes > 0 ? Fmt.bytes(junk.bytes) : t("Udah bersih") }
        detail =
            if cleanup.isScanning { t("Masih nyari...") }
            else if isLocked { t("Buka Setelan Mac buat kasih akses disk") }
            else if !junk.isKnown { t("Cek dulu, nggak ada yang dihapus") }
            else if let age = JunkTotal.age(cleanup, now: now) { t("Terakhir dicek %@", age) }
            else { junk.bytes > 0 ? t("bisa dikuras") : t("%@ kosong", Fmt.bytes(cleanup.disk.freeBytes)) }
        action = cleanup.isScanning ? .stop : isLocked ? .diskAccess : !junk.isKnown ? .check : .open
    }
}

/// What the scan ticks by itself, the same sum as the cleaning room.
@MainActor
struct JunkTotal {
    let items: [JunkItem]
    let isKnown: Bool
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var forever: Int64 { items.filter { $0.method == .permanent }.reduce(0) { $0 + $1.bytes } }
    var toTrash: Int64 { bytes - forever }

    init(_ cleanup: any CleanupService) {
        self.init(items: cleanup.suggestedJunk, cleanup)
    }

    /// How long ago the size was measured, once that is a day or more: the app runs for weeks.
    static func age(_ cleanup: any CleanupService, now: Date) -> String? {
        guard let last = cleanup.lastScan else { return nil }
        let days = Int(now.timeIntervalSince(last) / 86_400)
        return days >= 1 ? t("%ld hari lalu", days) : nil
    }

    /// What a click in the bubble may remove.
    static func sweepable(_ cleanup: any CleanupService) -> JunkTotal { JunkTotal(items: cleanup.sweepableJunk, cleanup) }

    private init(items: [JunkItem], _ cleanup: any CleanupService) {
        self.items = items
        isKnown = cleanup.lastScan != nil || cleanup.groups.contains { !$0.items.isEmpty }
    }
}
