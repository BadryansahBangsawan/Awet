import AwetCore
import AwetUI
import SwiftUI

/// Junk size only. Choosing and deleting happens in the main window.
struct CleaningPage: View {
    let model: IslandModel
    private var cleanup: any CleanupService { model.services.cleanup }

    var body: some View {
        let junk = JunkTotal(cleanup)
        HStack(spacing: 20) {
            Vessel(kind: .drop, size: 96, level: level(junk), color: Ink.sand)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(junk)).font(.awet(junk.isKnown && junk.bytes > 0 ? 34 : 20, .semibold))
                    .foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(detail(junk)).font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(2)
            }
            Spacer(minLength: 0)
            action(junk)
        }
        .padding(.horizontal, 8)
        .frame(height: 124)
    }

    private func level(_ junk: JunkTotal) -> Double {
        guard junk.bytes > 0 else { return 0 }
        let used = max(1, cleanup.disk.totalBytes - cleanup.disk.freeBytes)
        return min(0.95, max(0.12, Double(junk.bytes) / Double(used) * 2))
    }

    private func title(_ junk: JunkTotal) -> String {
        if cleanup.isCleaning { return t("Lagi dikuras...") }
        if cleanup.isScanning { return junk.bytes > 0 ? Fmt.bytes(junk.bytes) : t("Lagi dicari...") }
        if !junk.isKnown { return t("Belum dicek") }
        return junk.bytes > 0 ? Fmt.bytes(junk.bytes) : t("Udah bersih")
    }

    private func detail(_ junk: JunkTotal) -> String {
        if cleanup.isScanning { return t("Masih nyari...") }
        if !junk.isKnown { return t("Cek dulu, nggak ada yang dihapus") }
        return junk.bytes > 0 ? t("bisa dikuras") : t("%@ kosong", Fmt.bytes(cleanup.disk.freeBytes))
    }

    @ViewBuilder
    private func action(_ junk: JunkTotal) -> some View {
        if cleanup.isScanning {
            IconButton(icon: .close, tip: t("Berhenti nyari"), size: 44) { cleanup.cancelScan() }
        } else if !junk.isKnown {
            PillButton(title: t("Cek sekarang")) { Task { await cleanup.scan() } }
        } else {
            IconButton(icon: .open, tip: t("Buka Bersihkan"), size: 44, prominent: true) { model.leave(for: "cleanup") }
        }
    }
}

/// Junk without the user's own files, the same sum as the cleaning room.
@MainActor
struct JunkTotal {
    let items: [JunkItem]
    let isKnown: Bool
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var forever: Int64 { items.filter { $0.method == .permanent }.reduce(0) { $0 + $1.bytes } }
    var toTrash: Int64 { bytes - forever }

    init(_ cleanup: any CleanupService) {
        items = cleanup.groups.filter { !$0.kind.isPersonal }.flatMap(\.items)
        isKnown = cleanup.lastScan != nil || !items.isEmpty
    }

    /// What a click in the bubble may remove: only what the scan itself suggests.
    var suggested: JunkTotal { JunkTotal(items: items.filter(\.suggested), isKnown: isKnown) }

    private init(items: [JunkItem], isKnown: Bool) {
        self.items = items
        self.isKnown = isKnown
    }
}
