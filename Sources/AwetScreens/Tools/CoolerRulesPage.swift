import AwetCore
import AwetUI
import SwiftUI

/// Aturan: from which temperature each level runs, six habits, and one button that uses them.
struct CoolerRulesPage: View {
    let model: CoolerPageModel
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let cooler = services.cooler
        let rules = model.rules(cooler)
        let changed = model.isChanged(cooler)
        VStack(alignment: .leading, spacing: 0) {
            CoolerStairs(
                size: CGSize(width: roomSize.width, height: roomSize.height - 224), steps: rules.steps,
                chip: CoolerFacts.hottest(cooler.chip)
            ) { steps in model.edit(cooler) { $0.steps = steps } }
            cards(rules).padding(.top, 16)
            HStack(spacing: 8) {
                PillButton(t("Pakai aturan ini"), icon: .check, height: 42) { model.apply(cooler) }
                    .disabled(!changed)
                PillButton(t("Balikin awal"), icon: .rotateCcw, look: .card, height: 42) { model.restoreDefaults() }
                Spacer(minLength: 0)
                if cooler.link == .guardFailed {
                    Text(t("Pendinginnya nggak bisa diatur, aturan tetap disimpan"))
                        .font(.awet(12, .medium)).foregroundStyle(Color.floatText).lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
            .padding(.top, 24)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
    }

    private func cards(_ rules: CoolerRules) -> some View {
        let cooler = services.cooler
        let width: CGFloat = ((roomSize.width - 24) / 3).rounded(.down)
        func toggle(_ key: WritableKeyPath<CoolerRules, Bool>) -> (Bool) -> Void {
            { on in model.edit(cooler) { $0[keyPath: key] = on } }
        }
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                RuleCard(.droplets, t("Jaga embun"), t("2° di atas titik embun"), width: width) {
                    Icon(.lock, size: 17, color: .ink2)
                        .frame(width: 22, height: 42)
                        .contentShape(Rectangle())
                        .tip(t("Nggak bisa dimatiin"), t("Embun bisa ngerusak Mac"))
                        .accessibilityElement()
                        .accessibilityLabel(t("Selalu nyala, nggak bisa dimatiin karena embun bisa ngerusak Mac"))
                }
                RuleCard(.batteryCharging, t("Ikut suhu baterai"), CoolerFacts.batteryLine(rules), width: width) {
                    TubeSwitch(isOn: rules.followsBattery, label: t("Ikut suhu baterai"), onChange: toggle(\.followsBattery))
                }
                RuleCard(.moon, t("Senyap malam"), CoolerFacts.nightLine(rules), width: width) {
                    TubeSwitch(isOn: rules.quietAtNight, label: t("Senyap malam"), onChange: toggle(\.quietAtNight))
                }
            }
            GridRow {
                RuleCard(.laptop, t("Mac tidur"), t("Dingin mati duluan"), width: width) { EmptyView() }
                RuleCard(.plug, t("Lepas charger"), CoolerFacts.chargerLine(rules), width: width) {
                    TubeSwitch(isOn: rules.runsOnBattery, label: t("Lepas charger"), onChange: toggle(\.runsOnBattery))
                }
                RuleCard(.lightbulb, t("Lampu"), CoolerFacts.lightLine(rules), width: width) {
                    TubeSwitch(isOn: rules.light, label: t("Lampu"), onChange: toggle(\.light))
                }
            }
        }
    }
}

private struct RuleCard<Control: View>: View {
    let icon: IconName
    let title: String
    let detail: String
    let width: CGFloat
    let control: Control

    init(_ icon: IconName, _ title: String, _ detail: String, width: CGFloat, @ViewBuilder control: () -> Control) {
        (self.icon, self.title, self.detail, self.width, self.control) = (icon, title, detail, width, control())
    }

    var body: some View {
        HStack(spacing: 0) {
            Icon(icon, size: 20, color: .ink).frame(width: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.awet(13)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.85)
                Text(detail).font(.awet(12, .medium)).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            control
        }
        .padding(.trailing, 14)
        .frame(width: width, height: 58)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .circular))
        .accessibilityElement(children: .contain)
    }
}
