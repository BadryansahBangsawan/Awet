import AwetCore
import AwetUI
import SwiftUI

/// Riwayat kuras: every clean, newest first.
struct CleanHistoryPage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let records: [CleanRecord] = services.cleanup.history.sorted { $0.date > $1.date }
        let freed: Int64 = records.reduce(0) { $0 + $1.freedBytes }
        Group {
            if records.isEmpty {
                StateMessage(.history, level: 0, title: t("Belum pernah dikuras"), detail: t("Hasil kuras muncul di sini"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(records) { record in row(record, isLast: record.id == records.last?.id) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
                }
            }
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader {
            HStack(spacing: 12) {
                BackHeader(title: t("Riwayat"))
                if freed > 0 {
                    InfoPill { Reading(.eraser, t("Total dihapus permanen"), Fmt.bytes(freed)) }
                }
            }
        }
    }

    static func date(_ date: Date) -> String {
        "\(date.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale))), \(Fmt.clock(date))"
    }

    private func row(_ record: CleanRecord, isLast: Bool) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.value).foregroundStyle(Color.ink).lineLimit(1)
                Text(Self.date(record.date)).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
            }
            Spacer(minLength: 8)
            if record.freedBytes > 0 { amount(.eraser, t("Dihapus permanen"), record.freedBytes) }
            if record.trashedBytes > 0 { amount(.trash2, t("Masuk Tempat Sampah"), record.trashedBytes) }
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { if !isLast { Color.hairline.frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    private func amount(_ icon: IconName, _ label: String, _ bytes: Int64) -> some View {
        HStack(spacing: 7) {
            Icon(icon, size: 16, color: .ink2)
            Text(Fmt.bytes(bytes)).font(.reading).foregroundStyle(Color.ink)
        }
        .tip("\(label) \(Fmt.bytes(bytes))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(Fmt.bytes(bytes))")
    }
}
