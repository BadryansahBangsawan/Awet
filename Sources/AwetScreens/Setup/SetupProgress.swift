import AwetCore
import AwetUI
import SwiftUI

/// While a setup opens, and after it when something is missing.
struct SetupProgressView: View {
    struct Step: Identifiable {
        var id: UUID { item.id }
        var item: SetupItem
        /// nil while it waits or opens.
        var outcome: ItemOutcome?
    }

    let flow: SetupFlow
    let setupID: UUID
    let name: String
    let steps: [Step]
    /// nil after the run.
    var run: SetupRun?
    var report: SetupReport?
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let done = steps.filter { $0.outcome == .opened || $0.outcome == .alreadyOpen }
        let problems = steps.filter { $0.outcome?.isProblem == true }
        VStack(spacing: 16) {
            tank(done: done)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(steps) { step in tile(step) }
                }
            }
            .scrollIndicators(.never)
            .frame(height: 150)
        }
        .roomHeader {
            if run == nil { RoundButton(.chevronLeft, label: t("Balik ke daftar")) { flow.route = .list } }
            SetupSymbol(name: flow.setup(setupID)?.symbol ?? "square.grid.2x2")
            Text(name).font(.awet(16)).foregroundStyle(Color.ink).lineLimit(1)
            if run != nil {
                PillButton(t("Berhenti"), icon: .x, look: .card, height: 36) { flow.setups.cancelRun() }
            } else if let first = problems.first {
                PillButton(Self.fixTitle(first), icon: .search, look: .card, height: 36) { flow.card = .fix(first.id) }
            }
        }
    }

    private func tank(done: [Step]) -> some View {
        let count = steps.count
        let apps = SetupEdit.apps(done.map(\.item))
        let level = count == 0 ? 48 : 30 + 34 * Double(done.count) / Double(count)
        return SetupPool(apps: apps, level: level, logoSize: 84)
            .overlay(alignment: .top) {
                VStack(spacing: 6) {
                    Text(t("%d dari %d", done.count, count)).font(.awet(44)).foregroundStyle(Color.onTank)
                        .contentTransition(.numericText())
                    if run?.phase == .closing {
                        Text(t("Nutup yang lain dulu")).font(.body13).foregroundStyle(Color.onTank2)
                    } else if run?.phase == .arranging {
                        Text(t("Naruh jendela")).font(.body13).foregroundStyle(Color.onTank2)
                    } else {
                        ForEach(notes, id: \.self) { Text($0).font(.body13).foregroundStyle(Color.onTank2) }
                    }
                }
                .padding(.top, 36)
            }
            .frame(height: max(250, roomSize.height - 166))
            .accessibilityElement()
            .accessibilityLabel(t("%@, %d dari %d kebuka", name, done.count, count))
    }

    /// What went wrong besides the items.
    private var notes: [String] {
        guard let report else { return [] }
        var notes: [String] = []
        if report.windows == .noPermission { notes.append(t("Jendela belum diatur: izin Aksesibilitas belum ada")) }
        if case .placed(let placed, let all) = report.windows, placed < all { notes.append(t("%d dari %d jendela keatur", placed, all)) }
        if !report.modeProblems.isEmpty { notes.append(t("Sebagian mode Mac nggak bisa dipasang")) }
        let stayed = report.closes.filter { $0.outcome != .closed }.map(\.app.name)
        if !stayed.isEmpty { notes.append(t("Masih kebuka: %@", stayed.joined(separator: ", "))) }
        return notes
    }

    private func tile(_ step: Step) -> some View {
        let kind = SetupEdit.groups([step.item])[0].kind
        let title: String =
            switch kind {
            case .app(let app) where step.item.title == app.name: app.name
            default: step.item.title
            }
        let problem = step.outcome.flatMap { $0.isProblem ? $0 : nil }
        let opened = step.outcome == .opened || step.outcome == .alreadyOpen
        let word = problem.map(Self.short) ?? (step.outcome == .cancelled ? t("Dibatalin") : "")
        return ShelfTile(
            title, word: word, size: CGSize(width: 127, height: 150), objectSize: CGSize(width: 60, height: 60),
            label: [title, step.outcome?.text ?? t("Nunggu")].joined(separator: ", "),
            action: problem == nil ? nil : { flow.card = .fix(step.id) }
        ) {
            SetupObject(kind: kind, size: 60, level: opened ? 84 : problem != nil ? 0 : 18)
        } corner: {
            if opened { Icon(.check, size: 18) } else if problem != nil { Icon(.triangleAlert, size: 18, color: .floatText) }
        }
    }

    static func short(_ outcome: ItemOutcome) -> String {
        switch outcome {
        case .notFound(.appNotInstalled), .notFound(.fileGone): t("Nggak ketemu")
        case .notFound(.diskMissing): t("Disk belum dicolok")
        case .failed(.tooSlow): t("Belum siap")
        case .waitsForApproval: t("Nunggu izin")
        default: t("Gagal")
        }
    }

    static func fixTitle(_ step: Step) -> String {
        switch step.outcome {
        case .notFound(.appNotInstalled): t("Cari %@", step.item.title)
        case .waitsForApproval: t("Jalanin perintahnya")
        default: t("Beresin %@", step.item.title)
        }
    }
}

/// One item that did not open: why, and the ways out.
struct SetupFixCard: View {
    let flow: SetupFlow
    let setupID: UUID
    let item: SetupItem
    let outcome: ItemOutcome

    var body: some View {
        VStack(spacing: 14) {
            SetupObject(kind: SetupEdit.groups([item])[0].kind, size: 72, level: 0)
            VStack(spacing: 4) {
                Text(item.title).font(.awet(20)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
                Text(outcome.text).font(.body13).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            }
            if outcome == .waitsForApproval {
                Text(SetupSwitchCard.words(item)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.onTank)
                    .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.tank, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            }
            fix
            HStack(spacing: 10) {
                PillButton(t("Hapus"), icon: .trash2, look: .inset, width: 130, height: 44) { flow.remove([item.id], from: setupID) }
                PillButton(t("Tutup"), look: .inset, width: .infinity, height: 44) { flow.card = nil }
            }
        }
    }

    @ViewBuilder private var fix: some View {
        switch (outcome, item.content) {
        case (.notFound(.appNotInstalled), .app):
            button(t("Cari app-nya")) {
                guard let url = await SetupPanels.apps().first, let app = SetupEdit.app(at: url) else { return }
                await flow.replace(item.id, in: setupID, with: .app(app))
            }
        case (.notFound(.fileGone), .file(_, let app)):
            button(t("Pilih file lain")) {
                guard let url = await SetupPanels.files(folders: false, many: false).first else { return }
                await flow.replace(item.id, in: setupID, with: .file(path: url.path, app: app))
            }
        case (.notFound(.fileGone), .folder):
            button(t("Pilih folder lain")) {
                guard let url = await SetupPanels.files(folders: true, many: false).first else { return }
                await flow.replace(item.id, in: setupID, with: .folder(path: url.path))
            }
        case (.notFound(.fileGone), .command(let text, _, let terminal)):
            button(t("Pilih folder lain")) {
                guard let url = await SetupPanels.files(folders: true, many: false).first else { return }
                await flow.replace(item.id, in: setupID, with: .command(text: text, folder: url.path, terminal: terminal))
            }
        case (.waitsForApproval, _):
            button(t("Boleh, jalanin")) { await flow.retry(setupID, [item.id], runsCode: true) }
        default:
            button(t("Coba lagi")) { await flow.retry(setupID, [item.id]) }
        }
    }

    private func button(_ title: String, _ action: @escaping () async -> Void) -> some View {
        PillButton(title, icon: .refreshCw, width: .infinity, height: 48) { Task { await action() } }
    }
}
