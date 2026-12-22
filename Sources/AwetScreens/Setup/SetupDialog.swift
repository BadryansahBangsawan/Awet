import AwetCore
import AwetUI
import SwiftUI

/// Before a switch: what opens, what closes, running work and code that waits for a yes.
struct SetupSwitchCard: View {
    let flow: SetupFlow
    let plan: SwitchPlan

    var body: some View {
        let running = plan.questions.compactMap { question -> (AppReference, [RunningJob])? in
            if case .runningWork(let app, let jobs) = question { (app, jobs) } else { nil }
        }
        let code: [SetupItem] = plan.questions.flatMap { question -> [SetupItem] in if case .runsCode(let items) = question { items } else { [] } }
        VStack(spacing: 14) {
            Text(title(isSwitch: !plan.closes.isEmpty || !running.isEmpty))
                .font(.awet(22)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
            ScrollView {
                VStack(spacing: 14) {
                    if plan.closeOffer == nil {
                        group(.arrowUpRight, t("Dibuka")) {
                            ForEach(plan.opens) { opening in opened(opening) }
                        }
                    }
                    if !plan.closes.isEmpty {
                        group(.x, t("Ditutup"), hint: t("Klik yang mau dibiarin kebuka")) {
                            ForEach(plan.closes) { app in closed(app) }
                        }
                    }
                    ForEach(running, id: \.0.bundleID) { app, jobs in work(app, jobs) }
                    if !code.isEmpty { commands(code) }
                }
            }
            .frame(maxHeight: 400)
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 10) {
                PillButton(t("Batal"), look: .inset, width: 110, height: 48) { flow.cancel() }
                PillButton(plan.closeOffer == nil ? t("Ganti") : t("Tutup"), icon: .check, width: .infinity, height: 48) { Task { await flow.confirm() } }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func title(isSwitch: Bool) -> String {
        if plan.closeOffer != nil { return t("Tutup yang lain?") }
        return isSwitch ? t("Ganti ke %@", plan.setup.name) : t("Buka %@", plan.setup.name)
    }

    private func group<Content: View>(_ icon: IconName, _ title: String, hint: String = "", @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Icon(icon, size: 17)
                Text(title).font(.awet(14)).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                Text(hint).font(.awet(12, .medium)).foregroundStyle(Color.ink2)
            }
            ScrollView(.horizontal) { HStack(spacing: 12) { content() } }.scrollIndicators(.never)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 18, style: .circular))
    }

    @ViewBuilder private func opened(_ opening: SwitchPlan.Opening) -> some View {
        let kind = SetupEdit.groups([opening.item])[0].kind
        let missing: String? = if case .missing(let reason) = opening.state { reason.text } else { nil }
        Group {
            if case .app(let app) = kind {
                AppIcon(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: 44)
            } else {
                SetupObject(kind: kind, size: 44)
            }
        }
        .opacity(missing == nil ? 1 : 0.35)
        .overlay(alignment: .topTrailing) { if missing != nil { Icon(.triangleAlert, size: 16, color: .floatText) } }
        .tip(opening.item.title, missing ?? "")
        .accessibilityElement()
        .accessibilityLabel([opening.item.title, missing ?? ""].joined(separator: " "))
    }

    private func closed(_ app: AppReference) -> some View {
        let kept = flow.answers.keepOpen.contains(app.bundleID)
        return Button { flow.keep(app) } label: {
            AppIcon(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: 44)
                .opacity(kept ? 0.3 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if kept {
                        Icon(.lock, size: 13, color: .onPrimary).padding(3).background(Color.primaryFill, in: Circle())
                    }
                }
        }
        .buttonStyle(AwetPress(radius: 12))
        .tip(app.name, kept ? t("Dibiarin kebuka") : t("Bakal ditutup"))
        .accessibilityLabel(app.name)
        .accessibilityValue(kept ? t("Dibiarin kebuka") : t("Bakal ditutup"))
    }

    private func work(_ app: AppReference, _ jobs: [RunningJob]) -> some View {
        let closing = flow.answers.closeRunningWork.contains(app.bundleID)
        return HStack(spacing: 12) {
            SetupObject(kind: .terminal(folder: nil, terminal: nil), size: 44, color: .float)
            VStack(alignment: .leading, spacing: 2) {
                Text(jobs.isEmpty ? t("%@ mungkin masih jalanin sesuatu", app.name) : t("%@ masih jalanin %d kerjaan", app.name, jobs.count))
                    .font(.awet(14)).foregroundStyle(Color.ink).lineLimit(2)
                Text(closing ? t("Ditutup, kerjaannya berhenti") : t("Dibiarin kebuka")).font(.body13).foregroundStyle(Color.ink2)
            }
            Spacer(minLength: 0)
            TubeSwitch(isOn: closing, label: t("Tutup %@ juga", app.name)) { on in
                if on { flow.answers.closeRunningWork.insert(app.bundleID) } else { flow.answers.closeRunningWork.remove(app.bundleID) }
            }
        }
        .padding(14)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 18, style: .circular))
        .help(jobs.map(\.name).joined(separator: ", "))
    }

    private func commands(_ items: [SetupItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Setup ini dari file. Cek dulu sebelum dijalanin.")).font(.awet(14)).foregroundStyle(Color.ink)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in
                    Text(Self.words(item)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.onTank)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            .background(Color.tank, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            HStack(spacing: 10) {
                Tick(isOn: flow.answers.runsCode, label: t("Boleh jalanin")) { flow.answers.runsCode = $0 }
                Text(t("Boleh jalanin")).font(.body13).foregroundStyle(Color.ink)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 18, style: .circular))
    }

    /// The whole of what would run, never cut off.
    static func words(_ item: SetupItem) -> String {
        switch item.content {
        case .command(let text, let folder, _): folder.map { "\($0) $ \(text)" } ?? "$ \(text)"
        case .file(let path, _), .folder(let path): path
        case .website(let address, _): address
        case .app(let app): app.path ?? app.name
        }
    }
}
