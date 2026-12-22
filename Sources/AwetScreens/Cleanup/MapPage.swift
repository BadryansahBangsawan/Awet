import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// "Peta ruang": the disk as bubbles in one tank.
struct MapPage: View {
    let model: SpaceMapModel
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.isStill) private var isStill: Bool
    @State private var physics = BubblePhysics()
    @State private var grains = GrainField()
    /// Where the next contents grow from.
    @State private var origin: CGPoint?
    @State private var hovered: String?

    private var service: any SpaceMapService { services.spaceMap }
    private var nodes: [SpaceNode] { SpaceNode.shown(service.nodes.value ?? [], rest: t("Lainnya")) }
    private var tank: CGSize { CGSize(width: roomSize.width, height: max(120, roomSize.height - 48)) }
    private var signature: [String] { nodes.map { "\($0.id):\($0.bytes)" } }

    var body: some View {
        VStack(spacing: 12) {
            header
            water
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
        .background { backShortcut }
        .task {
            if case .idle = service.nodes { await model.reload(service) }
        }
        .onAppear {
            grains.isStill = isStill
            load()
        }
        .onChange(of: signature) { load() }
        .onChange(of: tank) { load() }
        .onDisappear { physics.release() }
    }

    private func load() {
        physics.load(nodes.map { ($0.id, $0.bytes) }, in: tank, from: isStill ? nil : origin)
        origin = nil
    }

    // MARK: Header

    private var header: some View {
        let disk = services.cleanup.disk
        return HStack {
            HStack(spacing: 10) {
                crumb(t("Seluruh disk")) { back(0) } label: {
                    HStack(spacing: 10) {
                        Icon(.hardDrive, size: 17)
                        Text(Fmt.bytes(disk.totalBytes)).font(.body13)
                    }
                }
                Icon(.chevronRight, size: 14, color: .ink2)
                crumb(t("Folder awal")) { back(0) } label: { Icon(.house, size: 17) }
                if model.trail.count > 2 {
                    Icon(.chevronRight, size: 14, color: .ink2)
                    crumb(model.trail[model.trail.count - 3].name) { back(model.trail.count - 2) } label: {
                        Text("…").font(.body13)
                    }
                }
                ForEach(Array(model.trail.enumerated().suffix(2)), id: \.offset) { index, step in
                    Icon(.chevronRight, size: 14, color: .ink2)
                    crumb(step.name) { back(index + 1) } label: {
                        Text(step.name).font(.body13).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(Color.card, in: Capsule(style: .circular))
            Spacer()
            RoundButton(.folderOpen, label: t("Pilih folder"), size: 36) { pickFolder() }
        }
        .frame(height: 36)
    }

    private func crumb<Label: View>(_ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action, label: label)
            .buttonStyle(AwetPress(radius: 10))
            .accessibilityLabel(name)
    }

    private var backShortcut: some View {
        KeyShortcut(key: .cancelAction) { back(model.trail.count - 1) }
            .disabled(model.trail.isEmpty)
    }

    private func back(_ depth: Int) {
        guard depth >= 0, depth < model.trail.count else { return }
        origin = CGPoint(x: tank.width / 2, y: (tank.height + BubblePhysics.waterTop) / 2)
        Task {
            await model.back(to: depth, service)
            if origin != nil { load() }
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = t("Lihat")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { await model.pick(url, service) }
        }
    }

    // MARK: Tank

    private var water: some View {
        let _ = physics.frame
        return ZStack(alignment: .topLeading) {
            // The surface is captured by value so that every frame is drawn, see `GrainLayer`.
            Canvas { [surface = physics.surface, ripple = physics.ripple] context, size in
                Self.drawWater(surface, ripple: ripple, in: context, size: size)
            }
                .accessibilityHidden(true)
            Text(t("%@ kosong", Fmt.bytes(services.cleanup.disk.freeBytes)))
                .font(.body13)
                .foregroundStyle(Color.onTank)
                .frame(width: tank.width, height: 16)
                .offset(y: 9)
            state
            ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                if let body = physics.body(node.id) { bubble(node, body, index: index) }
            }
            GrainLayer(field: grains)
        }
        .frame(width: tank.width, height: tank.height, alignment: .topLeading)
        .coordinateSpace(name: "map")
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .onContinuousHover(coordinateSpace: .named("map")) { hover($0) }
    }

    private static func drawWater(_ surface: WaterSurface, ripple: Double, in context: GraphicsContext, size: CGSize) {
        var path = Path()
        let steps = 96
        for i in 0...steps {
            let q = Double(i) / Double(steps)
            let y = BubblePhysics.waterTop + sin(q * 4 * .pi) * 3 + surface.value(at: q) * ripple
            let point = CGPoint(x: q * size.width, y: y)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(.waterBack))
    }

    @ViewBuilder private var state: some View {
        switch service.nodes {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spinner(size: 34, color: .onWater)
                Text(t("Lagi ngukur folder")).font(.cardTitle).foregroundStyle(Color.onWater)
            }
            .frame(width: tank.width, height: tank.height)
        case .failed(let message):
            VStack(spacing: 14) {
                Text(message).font(.cardTitle).foregroundStyle(Color.onWater).multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                PillButton(t("Coba lagi"), icon: .rotateCcw, width: 220) { Task { await model.reload(service) } }
            }
            .frame(width: tank.width, height: tank.height)
        case .ready:
            if nodes.isEmpty {
                Text(t("Folder ini kosong")).font(.cardTitle).foregroundStyle(Color.onWater)
                    .frame(width: tank.width, height: tank.height)
            }
        }
    }

    // MARK: Bubbles

    private func bubble(_ node: SpaceNode, _ body: BubblePhysics.Body, index: Int) -> some View {
        let look = Self.look(node.kind, index: index)
        let outside = !node.canOpen && node.kind != .system && !node.url.lastPathComponent.hasPrefix(SpaceNode.restID)
        let hint =
            node.kind == .system ? t("Ini macOS, nggak bisa dibersihin")
            : node.canOpen ? t("Klik buat buka, seret buat geser")
            : outside ? t("Klik buat lihat di Finder") : t("Gabungan yang kecil-kecil")
        return Bubble(
            look.kind, color: look.color, radius: body.radius, value: Self.short(node.bytes), name: node.name,
            opensOutside: outside, hint: hint
        ) {
            if node.canOpen { open(node) } else if outside { service.reveal(node.url) } else { nudge(node.id) }
        }
        .contextMenu {
            if node.kind != .system { Button(t("Tampilkan di Finder")) { service.reveal(node.url) } }
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("map"))
                .onChanged { if !isStill { physics.drag(node.id, to: $0.location) } }
                .onEnded { _ in physics.release() })
        .scaleEffect(max(0.01, body.grow.value))
        .position(x: body.x, y: body.y)
    }

    /// "62 GB" rather than "62,0 GB", as in the design.
    static func short(_ bytes: Int64) -> String {
        let size = Fmt.size(bytes)
        let value = size.value.hasSuffix(",0") || size.value.hasSuffix(".0") ? String(size.value.dropLast(2)) : size.value
        return "\(value) \(size.unit)"
    }

    private static func look(_ kind: SpaceNode.Kind, index: Int) -> (kind: VesselKind, color: Color) {
        switch kind {
        case .video: (.film, .water)
        case .photos: (.images, .sand2)
        case .apps: (.appWindow, .water)
        case .documents: (.fileText, .sand1)
        case .system: (.laptop, .onTank)
        case .other: (.folderOpen, .sand3)
        case .music: (.music, .sand1)
        case .folder: (.folder, [Color.water, .sand2, .sand1, .sand3][index % 4])
        }
    }

    private func open(_ node: SpaceNode) {
        guard !model.isMoving, let body = physics.body(node.id) else { return }
        let point = CGPoint(x: body.x, y: body.y)
        grains.burst(at: point, radius: body.radius, color: Self.look(node.kind, index: 0).color)
        if !isStill { physics.burst(node.id) }
        origin = point
        Task {
            await model.open(node.url, name: node.name, service)
            // The same contents again would not count as a change.
            if origin != nil { load() }
        }
    }

    private func nudge(_ id: String) {
        guard !isStill, let body = physics.body(id) else { return }
        physics.nudge(id, from: CGPoint(x: body.x, y: body.y + 20))
    }

    private func hover(_ phase: HoverPhase) {
        guard !isStill, case .active(let point) = phase else { hovered = nil; return }
        let under = physics.bodies.first { hypot($0.x - point.x, $0.y - point.y) < $0.radius }?.id
        // Only on the way in, so a resting pointer does not keep pushing.
        if let under, under != hovered { physics.nudge(under, from: point) }
        hovered = under
    }
}
