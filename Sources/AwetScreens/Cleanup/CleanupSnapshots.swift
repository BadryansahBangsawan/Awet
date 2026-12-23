import AwetCore
import AwetUI
import SwiftUI

/// Every state of the room as a named picture.
@MainActor
enum CleanupSnapshots {
    static func register(in registry: RoomRegistry) {
        window(registry, "bersihkan") { (CleanModel(), DemoCleanup()) }
        window(registry, "bersihkan-konfirmasi") {
            let cleanup = DemoCleanup(), model = CleanModel()
            model.ask(cleanup.groups)
            return (model, cleanup)
        }
        window(registry, "bersihkan-tong-sampah") {
            let model = CleanModel()
            model.asksTrash = true
            return (model, DemoCleanup())
        }
        window(registry, "bersihkan-sudah") { done(failures: []) }
        window(registry, "bersihkan-gagal") {
            let (model, cleanup) = done(failures: [
                .init(path: "/demo/Gradle", reason: t("Lagi dipakai app lain")),
                .init(path: "/demo/Xcode.xip", reason: t("Nggak punya izin")),
            ])
            model.failures = model.report?.result.failures ?? []
            return (model, cleanup)
        }
        window(registry, "bersihkan-cari", request: "junk.developer") { (CleanModel(), DemoCleanup()) }
        window(registry, "bersihkan-sudah-cari", request: "junk.mail") { done(failures: []) }
        window(registry, "rincian-cache") {
            let model = CleanModel()
            model.opened = .cache
            return (model, DemoCleanup())
        }
        window(registry, "rincian-proyek") {
            let model = CleanModel(), cleanup = DemoCleanup()
            model.opened = .project
            cleanup.groups[1].items = DemoCleanup.projects
            return (model, cleanup)
        }
        window(registry, "rincian-proyek-tanpa-folder") {
            let (model, cleanup) = withoutFolders()
            model.opened = .project
            return (model, cleanup)
        }
        window(registry, "rincian-proyek-folder") {
            let model = CleanModel(), cleanup = DemoCleanup()
            model.opened = .project
            model.showsFolders = true
            cleanup.groups[1].items = DemoCleanup.projects
            cleanup.projectFolders = [
                ProjectFolder(path: NSHomeDirectory() + "/Kerjaan"),
                ProjectFolder(path: "/Volumes/SSD punya studio/Arsip kerjaan/Klien lama dan proyek kampus", isReachable: false),
            ]
            return (model, cleanup)
        }
        window(registry, "rincian-proyek-baca") {
            let model = CleanModel(), cleanup = DemoCleanup()
            model.opened = .project
            cleanup.groups[1] = JunkGroup(kind: .project, state: .scanning)
            return (model, cleanup)
        }
        window(registry, "bersihkan-tanpa-folder") { withoutFolders() }
        window(registry, "bersihkan-baca-proyek") {
            let cleanup = DemoCleanup()
            cleanup.groups[1] = JunkGroup(kind: .project, state: .scanning)
            return (CleanModel(), cleanup)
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
        map(registry, "peta-ruang")
        map(registry, "peta-ruang-memuat") { $0.nodes = .loading(progress: nil) }
        map(registry, "peta-ruang-gagal") { $0.nodes = .failed(t("Folder nggak bisa dibaca")) }
        map(registry, "peta-ruang-kosong") { $0.nodes = .ready([]) }
        twins(registry, "file-kembar") { _, _ in }
        twins(registry, "foto-mirip") { model, _ in model.kind = .photos }
        twins(registry, "file-kembar-konfirmasi") { model, _ in model.isConfirming = true }
        twins(registry, "file-kembar-memuat") { _, service in service.files = .loading(progress: 0.4) }
        twins(registry, "file-kembar-kosong") { _, service in service.files = .ready([]) }
        twins(registry, "file-kembar-gagal") { _, service in service.files = .failed(t("Folder nggak bisa dibaca")) }
        twins(registry, "file-kembar-banyak") { _, service in
            service.files = .ready((1...9).map { i in
                DemoDuplicates.sample("Rekaman rapat mingguan yang namanya panjang banget \(i).mov", gigabytes: 1250, copies: 6)
            })
        }
    }

    private static func withoutFolders() -> (CleanModel, DemoCleanup) {
        let cleanup = DemoCleanup()
        cleanup.projectFolders = []
        cleanup.groups[1].items = []
        return (CleanModel(), cleanup)
    }

    private static func map(
        _ registry: RoomRegistry, _ name: String, _ prepare: @escaping @MainActor (DemoSpaceMap) -> Void = { _ in }
    ) {
        registry.snapshot(name, room: .cleanup, page: "map") {
            let spaceMap = DemoSpaceMap()
            prepare(spaceMap)
            var services = Demo.services()
            services.spaceMap = spaceMap
            return services
        }
    }

    private static func twins(
        _ registry: RoomRegistry, _ name: String,
        _ prepare: @escaping @MainActor (DuplicateModel, DemoDuplicates) -> Void
    ) {
        registry.snapshot(name) {
            let model = DuplicateModel(), duplicates = DemoDuplicates()
            prepare(model, duplicates)
            var services = Demo.services()
            services.duplicates = duplicates
            let pages = RoomRegistry()
            CleanupRooms.add(to: pages, clean: CleanModel(), twins: model, map: SpaceMapModel())
            let navigator = Navigator()
            navigator.open(.cleanup, page: "duplicates")
            return ShellView(services: services, registry: pages, navigator: navigator, isSnapshot: true)
        }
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

    private static func window(
        _ registry: RoomRegistry, _ name: String, size: CGSize = Metrics.windowSize, request: String? = nil,
        _ make: @escaping @MainActor () -> (CleanModel, DemoCleanup)
    ) {
        registry.snapshot(name, size: size) {
            let (model, cleanup) = make()
            let pages = RoomRegistry()
            CleanupRooms.add(to: pages, clean: model, twins: DuplicateModel(), map: SpaceMapModel())
            let navigator = Navigator()
            navigator.open(.cleanup, page: "clean", request: request)
            return ShellView(
                services: Demo.services(cleanup: cleanup), registry: pages, navigator: navigator, isSnapshot: true)
        }
    }
}

extension DemoDuplicates {
    /// A made up set, for the long list picture.
    static func sample(_ name: String, gigabytes: Double, copies: Int) -> DuplicateSet {
        let files = (1...copies).map { URL(fileURLWithPath: "/demo/\($0)/\(name)") }
        return DuplicateSet(id: name, name: name, bytesEach: Int64(gigabytes * 1e9), files: files, keep: files[0])
    }
}
