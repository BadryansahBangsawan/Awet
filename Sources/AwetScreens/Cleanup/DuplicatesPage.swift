import AwetCore
import AwetUI
import SwiftUI

/// "File kembar": identical files and similar photos. One of each set always stays.
struct DuplicatesPage: View {
    let model: DuplicateModel
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    private var service: any DuplicateService { services.duplicates }
    private var found: Loadable<[DuplicateSet]> { model.kind == .files ? service.files : service.photos }
    private var sets: [DuplicateSet] { model.sets(found.value ?? []) }
    private var columnWidth: CGFloat { roomSize.width - SideTank.width - Metrics.gap }

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gap) {
            tank
            VStack(spacing: 13) {
                IconTabs(
                    [TabItem(DuplicateModel.Kind.files, t("File"), .fileText), TabItem(.photos, t("Foto"), .images)],
                    selection: Binding(get: { model.kind }, set: { model.kind = $0 }))
                content
            }
            .frame(width: columnWidth, height: roomSize.height, alignment: .top)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .modifier(DuplicateDialogs(model: model, sets: sets))
        .task(id: model.kind) {
            if case .idle = found { await scan() }
        }
    }

    private func scan() async {
        model.forget()
        if model.kind == .files { await service.scanFiles() } else { await service.scanPhotos() }
    }

    private var isLoading: Bool {
        if case .loading = found { true } else { false }
    }

    private var tank: some View {
        let files = model.kind == .files
        let bytes = model.bytes(sets)
        let removable = model.removable(sets)
        // The design shows the sand as a share of what could go, not of the disk.
        let sand = removable > 0 ? (files ? 34.0 : 30) * Double(bytes) / Double(removable) : 0
        return SideTank(
            height: roomSize.height, level: files ? 66 : 52,
            layers: [TankLayer(id: "twins", percent: sand, color: .sand2)],
            icon: files ? .copy : .images, busy: isLoading, bytes: bytes,
            label: files ? t("Tandon kembar") : t("Tandon foto mirip"), spoken: t("%@ dicentang", Fmt.bytes(bytes)))
    }

    @ViewBuilder private var content: some View {
        switch found {
        case .idle:
            BigState(
                object: Vessel(.searchCheck, size: 130, level: 30), title: t("Belum dicari"), button: t("Cari"),
                icon: .search) { Task { await scan() } }
        case .loading(let progress):
            BigState(
                object: Vessel(.searchCheck, size: 130, level: (progress ?? 0.4) * 100, color: .sand2),
                title: model.kind == .files ? t("Lagi nyari yang kembar") : t("Lagi nyari yang mirip"),
                detail: progress.map { "\(Int($0 * 100))%" } ?? "", button: t("Berhenti"), icon: .x
            ) { service.cancel() }
        case .failed(let message):
            StateMessage.failed(message) { Task { await scan() } }
        case .ready:
            if sets.isEmpty {
                BigState(
                    object: Vessel(.sparkles, size: 130, level: 88),
                    title: model.kind == .files ? t("Nggak ada file kembar") : t("Nggak ada foto mirip"),
                    detail: limit, button: t("Cari lagi"), icon: .refreshCw
                ) { Task { await scan() } }
            } else {
                list
            }
        }
    }

    private var limit: String {
        model.kind == .photos && service.photosAreLimited ? t("Fotonya kebanyakan, jadi baru sebagian yang dicek.") : ""
    }

    private var list: some View {
        let files = model.kind == .files
        let count = model.selected(sets).count
        return VStack(spacing: 13) {
            ScrollView {
                LazyVStack(spacing: 13) {
                    if files {
                        ForEach(sets) { CopyRow(model: model, set: $0, width: columnWidth) }
                    } else {
                        ForEach(sets) { PhotoRows(model: model, set: $0, width: columnWidth) }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            if !limit.isEmpty { Text(limit).font(.note).foregroundStyle(Color.ink2) }
            PillButton(
                count == 0 ? t("Belum ada yang dicentang") : files ? t("Buang %lld salinan", count) : t("Buang %lld foto", count), icon: .trash2, width: .infinity,
                height: 52, isBusy: model.isTrashing
            ) { model.isConfirming = true }
            .disabled(count == 0)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.bottom, files ? 24 : 6)
    }
}

/// The question before the trash, and what could not go.
private struct DuplicateDialogs: ViewModifier {
    let model: DuplicateModel
    let sets: [DuplicateSet]
    @Environment(\.services) private var services: AppServices

    func body(content: Content) -> some View {
        content
            .modalCard(isPresented: Binding(get: { model.isConfirming }, set: { model.isConfirming = $0 }), width: 312) {
                question
            }
            .modalCard(
                isPresented: Binding(get: { !model.failures.isEmpty }, set: { if !$0 { model.failures = [] } }), width: 360
            ) {
                FailureList(failures: model.failures) { model.failures = [] }
            }
    }

    private var question: some View {
        DuplicateQuestion(
            files: model.kind == .files, count: model.selected(sets).count, bytes: model.bytes(sets),
            cancel: { model.isConfirming = false }, confirm: { Task { await model.trash(sets, services.duplicates) } })
    }
}

struct DuplicateQuestion: View {
    let files: Bool
    let count: Int
    let bytes: Int64
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(.trash2, size: 22)
                Text(files ? t("Buang %lld salinan?", count) : t("Buang %lld foto?", count)).font(.cardTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 10) {
                Vessel(.trash2, size: 87, level: 42, color: .sand2)
                VStack(spacing: 1) {
                    Text(Fmt.bytes(bytes)).font(.value)
                    Text(t("Ke Tong Sampah, bisa dibalikin")).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                    Text(t("Satu dari tiap kelompok tetap disimpan")).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 38, action: cancel)
                PillButton(t("Buang"), icon: .trash2, width: .infinity, height: 38, action: confirm)
            }
        }
        .foregroundStyle(Color.ink)
    }
}
