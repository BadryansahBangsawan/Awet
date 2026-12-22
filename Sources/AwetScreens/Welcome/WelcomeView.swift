import AppKit
import AwetCore
import AwetUI
import SwiftUI

/// First run over the whole window: hello, permissions, limit.
struct WelcomeView: View {
    @State private var model: WelcomeModel
    /// Water over the window between hello and the rest, and on the way out.
    @State private var flood = 0.0
    @State private var isWashing = false
    @State private var goesBack = false
    @Environment(\.isStill) private var isStill: Bool
    @Environment(Navigator.self) private var navigator: Navigator

    init(model: WelcomeModel) { _model = State(initialValue: model) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.canvas
                page(proxy.size)
                    .id(model.step)
                    .transition(slide)
                if model.step != .hello {
                    WelcomeDots(count: model.steps.count, index: model.index)
                        .frame(width: proxy.size.width)
                        .offset(y: 24)
                    bottom(proxy.size)
                }
                WelcomeFlood(level: flood)
            }
            .animation(isStill || isWashing ? nil : Motion.card, value: model.step)
        }
        .disabled(isWashing)
        .background {
            // Escape steps back; it never skips the first run.
            Button("", action: back).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.recheckDisk() }
        }
        .task { await model.recheckDisk() }
        .transition(isStill ? .identity : .welcomeDrain)
        .zIndex(1)
    }

    @ViewBuilder private func page(_ size: CGSize) -> some View {
        switch model.step {
        case .hello: WelcomeHello(size: size, start: next)
        case .permissions: WelcomePermissions(model: model, size: size)
        case .limit: WelcomeLimit(model: model, size: size)
        }
    }

    private var slide: AnyTransition {
        guard !isStill, !isWashing else { return .identity }
        let side: CGFloat = goesBack ? -70 : 70
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: side)), removal: .opacity.combined(with: .offset(x: -side)))
    }

    // MARK: Bottom row

    private func bottom(_ size: CGSize) -> some View {
        let isLimit: Bool = model.step == .limit
        let title: String = !isLimit ? (model.isLast ? t("Mulai pakai") : t("Lanjut"))
            : model.limitError == nil ? t("Pakai %@", "\(model.limit)%") : t("Lanjut aja")
        return ZStack {
            PillButton(title, icon: isLimit ? .check : .arrowRight, width: 200, height: 52, action: next)
                .keyboardShortcut(.defaultAction)
            RoundButton(.arrowLeft, label: t("Kembali"), size: 52, action: back)
                .offset(x: -138)
        }
        .frame(width: size.width, height: 52)
        .offset(y: size.height - 78)
    }

    // MARK: Going on

    private func next() {
        guard !isWashing else { return }
        goesBack = false
        if model.step == .hello {
            wash { _ = model.advance() }
        } else if model.step == .limit {
            Task { if await model.confirmLimit() { goOn() } }
        } else {
            goOn()
        }
    }

    private func goOn() {
        guard !isWashing else { return }
        if model.isLast { leave() } else { _ = model.advance() }
    }

    private func back() {
        guard !isWashing, model.index > 0 else { return }
        goesBack = true
        if model.index == 1 { wash(model.back) } else { model.back() }
    }

    /// Water rises over this step, `change` happens under it, then it sinks.
    private func wash(_ change: @escaping () -> Void) {
        guard !isStill else { return change() }
        isWashing = true
        withAnimation(WelcomeMotion.rise) {
            flood = 1
        } completion: {
            change()
            withAnimation(WelcomeMotion.drain) { flood = 0 } completion: { isWashing = false }
        }
    }

    /// The same water, but Ringkas is behind it when it sinks.
    private func leave() {
        guard !isStill else {
            navigator.open(.summary)
            return model.finish()
        }
        isWashing = true
        withAnimation(WelcomeMotion.rise) {
            flood = 1
        } completion: {
            navigator.open(.summary)
            // Ringkas is built for the first time under the full water; the wait keeps that from eating the first frames.
            withAnimation(WelcomeMotion.drain.delay(0.3)) { model.finish() }
        }
    }
}

struct WelcomeDots: View {
    let count: Int
    let index: Int
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                Capsule(style: .circular)
                    .fill(i == index ? Color.float : Color.idle)
                    .frame(width: i == index ? 24 : 8, height: 8)
            }
        }
        .frame(height: 10)
        .motion(Motion.slide, value: index)
        .accessibilityElement()
        .accessibilityLabel(t("Langkah %@ dari %@", "\(index + 1)", "\(count)"))
    }
}
