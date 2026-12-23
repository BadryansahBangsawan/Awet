import AwetCore
import AwetUI
import SwiftUI

/// The one page of the Setup room: list, editor, record, progress, and the cards above them.
struct SetupRoomView: View {
    /// What search, the island, the mascot and a shortcut ask the room to open: "open." and the setup's id.
    static let openRequest = "open."
    /// The yes to "Tutup yang lain?": "close." and the offer's id.
    static let closeRequest = "close."
    /// A setup file opened from Finder: "import." and its path.
    static let importRequest = "import."

    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var made: SetupFlow?
    /// A fixed starting point, for pictures and tests.
    var initial: (@MainActor (any SetupService) -> SetupFlow)?

    var body: some View {
        Group {
            if let flow = made { SetupPage(flow: flow) } else { Color.clear }
        }
        .onAppear {
            if made == nil { made = initial?(services.setups) ?? SetupFlow(setups: services.setups, preferences: services.preferences) }
            take()
        }
        .onChange(of: navigator.request) { take() }
    }

    private func take() {
        guard let flow = made, let request = navigator.request else { return }
        if request == "report" {
            navigator.request = nil
            flow.route = .report
            return
        }
        if request.hasPrefix(Self.importRequest) {
            navigator.request = nil
            flow.importFile(URL(fileURLWithPath: String(request.dropFirst(Self.importRequest.count))))
            return
        }
        if request.hasPrefix(Self.closeRequest) {
            navigator.request = nil
            flow.route = .list
            if let id = UUID(uuidString: String(request.dropFirst(Self.closeRequest.count))) { Task { await flow.accept(id) } }
            return
        }
        guard request.hasPrefix(Self.openRequest) else { return }
        navigator.request = nil
        if let id = UUID(uuidString: String(request.dropFirst(Self.openRequest.count))) {
            flow.route = .list
            Task { await flow.start(id) }
        }
    }
}

private struct SetupPage: View {
    @Bindable var flow: SetupFlow
    @Environment(\.isWindowVisible) private var isWindowVisible: Bool

    var body: some View {
        content
            .overlay(alignment: .bottom) { toast.padding(.bottom, 8) }
            .modalCard(
                isPresented: Binding(get: { flow.card != nil }, set: { if !$0 { flow.card = nil } }), width: cardWidth, padding: 20, radius: 26
            ) {
                if let card = flow.card { SetupCardView(flow: flow, card: card) }
            }
            .modalCard(
                isPresented: Binding(get: { flow.plan != nil }, set: { if !$0 { flow.cancel() } }), width: 400, padding: 20, radius: 26
            ) {
                if let plan = flow.plan { SetupSwitchCard(flow: flow, plan: plan) }
            }
    }

    private var cardWidth: CGFloat {
        if case .trigger = flow.card { 400 } else { 440 }
    }

    @ViewBuilder private var content: some View {
        if let run = flow.setups.run {
            SetupProgressView(
                flow: flow, setupID: run.setup.id, name: run.setup.name,
                steps: run.items.map { item in
                    let outcome: ItemOutcome? = if case .done(let done) = item.state { done } else { nil }
                    return .init(item: item.item, outcome: outcome)
                }, run: run)
        } else {
            switch flow.route {
            case .list: SetupListView(flow: flow)
            case .record: SetupRecordView(flow: flow)
            case .editor(let id):
                if let setup = flow.setup(id) { SetupEditorView(flow: flow, setup: setup).id(id) } else { SetupListView(flow: flow) }
            case .report:
                if let report = flow.setups.lastReport {
                    SetupProgressView(
                        flow: flow, setupID: report.setupID, name: report.name,
                        steps: flow.items(of: report).map { .init(item: $0.item, outcome: $0.outcome) }, report: report)
                } else {
                    SetupListView(flow: flow)
                }
            }
        }
    }

    private struct Undo: Equatable {
        var setup: UUID
        var isSeen: Bool
    }

    @ViewBuilder private var toast: some View {
        if let trouble = flow.trouble {
            SetupToast(text: trouble, button: t("Oke")) { flow.dismissTrouble() }
        } else if let deleted = flow.setups.deleted {
            SetupToast(text: t("%@ dihapus", deleted.name), button: t("Batalin")) { flow.setups.undoDelete() }
                .task(id: Undo(setup: deleted.id, isSeen: isWindowVisible)) { if isWindowVisible { await flow.endUndo(of: deleted.id) } }
        }
    }
}
