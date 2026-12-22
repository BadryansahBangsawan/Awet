import AwetCore
import AwetUI
import SwiftUI

/// Opening a setup from the island or the mascot. The window comes up only when there is something to ask or to fix.
@MainActor
enum SetupLaunch {
    static func open(_ id: UUID, _ setups: any SetupService, showWindow: (String) -> Void) async {
        guard let plan = await setups.plan(for: id) else { return }
        await open(plan, setups, showWindow: showWindow)
    }

    static func open(_ plan: SwitchPlan, _ setups: any SetupService, showWindow: (String) -> Void) async {
        if plan.needsConfirmation { return showWindow("setup:open.\(plan.setup.id.uuidString)") }
        if await setups.open(plan)?.isClean == false { showWindow("setup:report") }
    }
}

struct SetupLogos: View {
    let apps: [AppReference]
    var size: CGFloat
    var spacing: CGFloat
    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(apps.prefix(3))) { app in
                AppIcon(bundleID: app.bundleID, url: app.path.map { URL(fileURLWithPath: $0) }, size: size)
                    .accessibilityLabel(app.name)
            }
        }
    }
}

struct SetupGlyph: View {
    let symbol: String
    var color: Color
    var body: some View {
        Group {
            switch symbol {
            case "chevron.left.forwardslash.chevron.right": Icon(.codeXml, size: 18, color: color)
            case "wrench.and.screwdriver": Icon(.wrench, size: 18, color: color)
            default:
                Image(systemName: symbol == "graduationcap" ? "book" : symbol)
                    .resizable().scaledToFit().foregroundStyle(color).frame(width: 18, height: 15)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

/// The setups in the mascot's bubble.
struct SetupChoices: View {
    let bubble: Bubble
    @State private var hovered: UUID?

    var body: some View {
        if bubble.setups.count > 5 {
            ScrollView { rows }.frame(width: 284, height: 290)
        } else {
            rows
        }
    }

    private var rows: some View {
        let lit = hovered ?? bubble.active ?? bubble.setups.first?.id
        return VStack(spacing: 6) {
            ForEach(bubble.setups) { setup in
                Button { bubble.pick(setup.id) } label: {
                    HStack(spacing: 11) {
                        SetupGlyph(symbol: setup.symbol, color: Ink.onWater)
                        Text(setup.name).font(.awet(16)).foregroundStyle(Ink.onWater).lineLimit(1)
                        Spacer(minLength: 0)
                        SetupLogos(apps: setup.logos, size: 20, spacing: 6)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 284, height: 48)
                    .background(lit == setup.id ? Ink.water : .clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .onHover { if $0 { hovered = setup.id } }
                .accessibilityLabel(t("Buka %@", setup.name))
            }
        }
    }
}
