import AwetCore
import AwetUI
import SwiftUI

/// Common to the three pages: a Finder request jumps to Terpasang, and failures show as a card in words.
struct AppsPageChrome: ViewModifier {
    let model: AppsModel
    @Environment(Navigator.self) private var navigator: Navigator

    func body(content: Content) -> some View {
        let message = Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })
        content
            .task(id: model.service.requestedUninstall) {
                guard model.service.requestedUninstall != nil else { return }
                navigator.open(.apps, page: "installed")
                await model.takeRequest()
            }
            .modalCard(isPresented: message, width: 340) {
                VStack(spacing: 14) {
                    Icon(.triangleAlert, size: 28, color: .floatText)
                    Text(model.message ?? "").font(.note).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PillButton(t("Oke"), width: .infinity, height: 40) { model.message = nil }
                }
            }
    }
}

extension View {
    func appsPage(_ model: AppsModel) -> some View { modifier(AppsPageChrome(model: model)) }
}

/// Loading state of a whole page.
struct AppsWaiting: View {
    let title: String
    var body: some View {
        VStack(spacing: 14) {
            Spinner(size: 28)
            Text(title).font(.note).foregroundStyle(Color.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A question before something is removed: what happens, in words.
struct AppsQuestion: View {
    let title: String
    let detail: String
    let button: String
    let icon: IconName
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(title).font(.cardTitle).foregroundStyle(Color.ink)
                Text(detail).font(.note).foregroundStyle(Color.ink2)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                PillButton(t("Batal"), look: .inset, width: .infinity, height: 40, action: cancel)
                PillButton(button, icon: icon, width: .infinity, height: 40, action: confirm)
            }
        }
    }
}

/// Every path behind one finding, each with a way to see it in Finder.
struct PathList: View {
    let title: String
    let detail: String
    let rows: [(path: URL, note: String)]
    let reveal: (URL) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.cardTitle).foregroundStyle(Color.ink)
                    if !detail.isEmpty {
                        Text(detail).font(.awet(12, .medium)).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                RoundButton(.x, label: t("Tutup"), size: 28, look: .inset, action: close)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in line(row.path, row.note) }
                }
            }
            .frame(height: min(300, CGFloat(rows.count) * 46))
        }
    }

    private func line(_ url: URL, _ note: String) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).font(.body13).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                Text(note.isEmpty ? (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath : note)
                    .font(.awet(12, .medium)).foregroundStyle(note.isEmpty ? Color.ink2 : .floatText)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            RoundButton(.folderOpen, label: t("Lihat %@ di Finder", url.lastPathComponent), size: 30, look: .card) {
                reveal(url)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 10, style: .circular))
    }
}

/// `Tank` takes over a change one step late: its `onChange` closures still hold the values from before it. One more
/// change that draws nothing, right after, makes it catch up.
struct CaughtUpTank<Content: View>: View {
    /// Everything the tank animates towards.
    let inputs: [Double]
    /// Builds the tank; the layer passed in goes last in its `layers`.
    @ViewBuilder let tank: (TankLayer) -> Content

    @State private var step = 0

    var body: some View {
        tank(TankLayer(id: "step\(step)", percent: 0, color: .clear))
            .task(id: inputs) {
                try? await Task.sleep(for: .milliseconds(30))
                if !Task.isCancelled { step = 1 - step }
            }
    }
}
