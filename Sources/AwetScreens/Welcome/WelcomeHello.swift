import AwetCore
import AwetUI
import SwiftUI

/// Step 1: the window is a tank, the logo floats in it.
struct WelcomeHello: View {
    let size: CGSize
    let start: () -> Void
    @State private var arrived = false
    @State private var lift = 0.0
    @Environment(\.isStill) private var isStill: Bool

    private static let level = 48.0

    var body: some View {
        let shown: Bool = arrived || isStill
        let line: CGFloat = size.height - Self.level * (size.height - 36) / 100
        ZStack(alignment: .topLeading) {
            Color.tank
            Tank(level: shown ? Self.level : 0, label: "Awet")
            WelcomeLogo(size: 260.7, water: shown ? 1 : 0, lift: shown ? lift : 170)
                .contentShape(Rectangle())
                .onTapGesture(perform: hop)
                .frame(width: size.width)
                .offset(y: shown ? line - 219.5 : size.height * 0.62)
                .motion(.interpolatingSpring(stiffness: 60, damping: 8), value: arrived)
                .motion(.interpolatingSpring(stiffness: 150, damping: 9), value: lift)
            Text(verbatim: "Awet")
                .font(.awet(64))
                .kerning(-3)
                .foregroundStyle(Color.onWater)
                .frame(width: size.width, height: 80)
                .offset(y: line + 43)
                .accessibilityAddTraits(.isHeader)
            Button(action: start) {
                HStack(spacing: 9) {
                    Text(t("Mulai")).font(.awet(15)).foregroundStyle(Color.onTank)
                    Icon(.arrowRight, size: 18, color: .float)
                }
                .frame(width: 200, height: 52)
                .background(Color.onWater, in: Capsule(style: .circular))
            }
            .buttonStyle(AwetPress(radius: 26))
            .keyboardShortcut(.defaultAction)
            .frame(width: size.width)
            .offset(y: (line + 170.5).rounded())
        }
        .onAppear { arrived = true }
    }

    /// A tap makes the ball jump and fall back.
    private func hop() {
        guard !isStill, lift == 0 else { return }
        lift = 60
        Task {
            try? await Task.sleep(for: .milliseconds(170))
            lift = 0
        }
    }
}
