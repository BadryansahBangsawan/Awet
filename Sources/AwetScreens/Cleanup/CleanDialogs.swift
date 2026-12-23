import AwetCore
import AwetUI
import SwiftUI

/// The question before cleaning, and the list of what could not be removed.
struct CleanDialogs: ViewModifier {
    let model: CleanModel
    @Environment(\.services) private var services: AppServices

    func body(content: Content) -> some View {
        content
            .modalCard(isPresented: Binding(get: { model.isConfirming }, set: { model.isConfirming = $0 }), width: 312) {
                CleanQuestion(permanent: model.askedPermanent, trash: model.askedTrash) {
                    model.isConfirming = false
                } confirm: {
                    Task { await model.confirm(services.cleanup) }
                }
            }
            .modalCard(isPresented: Binding(get: { model.asksTrash }, set: { model.asksTrash = $0 }), width: 312) {
                TrashQuestion(trash: services.cleanup.trash ?? TrashContent(bytes: 0, count: 0)) {
                    model.asksTrash = false
                } confirm: {
                    Task { await model.emptyTrash(services.cleanup) }
                }
            }
            .modalCard(
                isPresented: Binding(get: { !model.failures.isEmpty }, set: { if !$0 { model.failures = [] } }), width: 360
            ) {
                FailureList(
                    failures: model.failures,
                    retry: model.report?.failedItems.isEmpty == false ? { model.retry(services.cleanup) } : nil
                ) { model.failures = [] }
            }
    }
}

struct CleanQuestion: View {
    let permanent: Int64
    let trash: Int64
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(.brushCleaning, size: 22)
                Text(t("Kuras %@?", Fmt.bytes(permanent + trash))).font(.cardTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 10) {
                if permanent > 0 {
                    outcome(
                        Vessel(.eraser, size: 87, level: 62, color: .float), permanent, t("Hapus permanen"),
                        t("Nggak bisa dibalikin. Ruangnya langsung kosong."))
                }
                if trash > 0 {
                    outcome(
                        Vessel(.trash2, size: 87, level: 42, color: .sand2), trash, t("Bisa dibalikin"),
                        t("Masuk Tong Sampah. Ruangnya baru kosong setelah Tong Sampah dikosongin."))
                }
            }
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 38, action: cancel)
                PillButton(t("Kuras"), icon: .brushCleaning, width: .infinity, height: 38, action: confirm)
            }
        }
        .foregroundStyle(Color.ink)
    }

    private func outcome(_ object: Vessel, _ bytes: Int64, _ word: String, _ detail: String) -> some View {
        VStack(spacing: 10) {
            object
            VStack(spacing: 1) {
                Text(Fmt.bytes(bytes)).font(.value)
                Text(word).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .tip("\(Fmt.bytes(bytes)), \(word)", detail)
    }
}

struct TrashQuestion: View {
    let trash: TrashContent
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(t("Kosongin Tong Sampah?")).font(.cardTitle).accessibilityAddTraits(.isHeader)
            Vessel(.trash2, size: 87, level: 62, color: .float).accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(Fmt.bytes(trash.bytes)).font(.value)
                Text(t("Isinya (%lld) hilang permanen, termasuk yang kamu buang sendiri.", trash.count))
                    .font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 38, action: cancel)
                PillButton(t("Kosongin"), icon: .trash2, width: .infinity, height: 38, action: confirm)
            }
        }
        .foregroundStyle(Color.ink)
    }
}

struct FailureList: View {
    let failures: [CleanResult.Failure]
    var retry: (() -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Icon(.shieldAlert, size: 22, color: .floatText)
                Text(t("%lld gagal", failures.count)).font(.cardTitle)
            }
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(failures) { failure in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: failure.path).lastPathComponent)
                                .font(.body13).lineLimit(1).truncationMode(.middle)
                            Text(failure.reason).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(failure.path)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(height: min(220, CGFloat(failures.count) * 44))
            HStack(spacing: 8) {
                if let retry {
                    PillButton(t("Coba lagi"), icon: .rotateCcw, look: .inset, width: .infinity, height: 38, action: retry)
                }
                PillButton(t("Lanjut"), icon: .arrowRight, width: .infinity, height: 38, action: close)
            }
        }
        .foregroundStyle(Color.ink)
    }
}
