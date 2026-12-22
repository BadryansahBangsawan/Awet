import AwetCore
import AwetUI
import SwiftUI

/// Every state of the room as a named picture.
@MainActor
enum CleanupSnapshots {
    static func register(in registry: RoomRegistry) {
        window(registry, "bersihkan") { (CleanModel(), DemoCleanup()) }
        window(registry, "bersihkan-konfirmasi", card: (312, { model in
            AnyView(CleanQuestion(permanent: model.askedPermanent, trash: model.askedTrash, cancel: {}, confirm: {}))
        })) {
            let cleanup = DemoCleanup(), model = CleanModel()
            model.ask(cleanup.groups)
            return (model, cleanup)
        }
        window(registry, "bersihkan-sudah") { done(failures: []) }
        window(registry, "bersihkan-gagal", card: (360, { model in
            AnyView(FailureList(failures: model.failures, retry: {}, close: {}))
        })) {
            let (model, cleanup) = done(failures: [
                .init(path: "/demo/Gradle", reason: t("Lagi dipakai app lain")),
                .init(path: "/demo/Xcode.xip", reason: t("Nggak punya izin")),
            ])
            model.failures = model.report?.result.failures ?? []
            return (model, cleanup)
        }
        window(registry, "rincian-cache") {
            let model = CleanModel()
            model.opened = .cache
            return (model, DemoCleanup())
        }
        window(registry, "bersihkan-memindai") {
            var groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
            groups[0] = DemoCleanup.full[0]
            var project = DemoCleanup.full[1]
            project.state = .scanning
            project.items = [project.items[0]]
            project.items[0].bytes = 6_800_000_000
            groups[1] = project
            let cleanup = DemoCleanup(groups: groups)
            cleanup.isScanning = true
            cleanup.lastScan = nil
            return (CleanModel(), cleanup)
        }
        window(registry, "bersihkan-tanpa-izin") {
            let cleanup = DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0, state: .needsDiskAccess) })
            cleanup.hasDiskAccess = false
            return (CleanModel(), cleanup)
        }
        window(registry, "bersihkan-kosong") {
            let cleanup = DemoCleanup(groups: JunkKind.allCases.map { JunkGroup(kind: $0, state: .ready) })
            cleanup.disk.freeBytes = 93_000_000_000
            return (CleanModel(), cleanup)
        }
        window(registry, "bersihkan-besar", size: CGSize(width: 1400, height: 900)) { (CleanModel(), DemoCleanup()) }
    }

    /// The finished screen of the design: the five kinds that start ticked are gone.
    private static func done(failures: [CleanResult.Failure]) -> (CleanModel, DemoCleanup) {
        let cleanup = DemoCleanup(), model = CleanModel()
        let asked = cleanup.groups.filter { !$0.kind.isPersonal }.map { ($0.kind, $0.items) }
        let items = asked.flatMap(\.1)
        var result = CleanResult(
            freedBytes: items.filter { $0.method == .permanent }.bytes, trashedBytes: items.filter { $0.method == .trash }.bytes)
        result.failures = failures
        model.show(CleanReport(result: result, asked: asked))
        cleanup.disk.freeBytes = 64_100_000_000
        for i in cleanup.groups.indices where !cleanup.groups[i].kind.isPersonal { cleanup.groups[i].items = [] }
        return (model, cleanup)
    }

    /// Cards are drawn around the shell here: the picture renderer does not draw the view `windowCard` adds.
    private static func window(
        _ registry: RoomRegistry, _ name: String, size: CGSize = Metrics.windowSize,
        card: (width: CGFloat, view: @MainActor (CleanModel) -> AnyView)? = nil,
        _ make: @escaping @MainActor () -> (CleanModel, DemoCleanup)
    ) {
        registry.snapshot(name, size: size) {
            let (model, cleanup) = make()
            let pages = RoomRegistry()
            CleanupRooms.add(to: pages, clean: model)
            let navigator = Navigator()
            navigator.open(.cleanup, page: "clean")
            let shell = ShellView(
                services: Demo.services(cleanup: cleanup), registry: pages, navigator: navigator, isSnapshot: true)
            guard let card else { return AnyView(shell) }
            return AnyView(AwetRoot(reduceMotion: true) {
                shell.modalCard(isPresented: .constant(true), width: card.width) { card.view(model) }
            })
        }
    }
}
