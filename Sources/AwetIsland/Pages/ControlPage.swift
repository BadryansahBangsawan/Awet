import AwetCore
import AwetUI
import SwiftUI

struct ControlPage: View {
    let model: IslandModel
    private var control: ControlModel { model.models.control }

    var body: some View {
        Ticking(model: model, every: control.ends == nil ? 3600 : 5) { now in
            HStack(spacing: 20) {
                IslandVessel(.laptop, size: 96, level: control.share(at: now))
                VStack(alignment: .leading, spacing: 10) {
                    Text(answer(now)).font(.awet(30, .semibold)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.numericText(countsDown: true))
                    if let problem = control.problem { note(problem) } else { lengths }
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    IconButton(icon: .monitor, tip: t("Matiin layar"), size: 48) { control.turnScreenOff() }
                        .overlay { Slash(size: 48, color: Ink.text, gap: .black) }
                        .overlay { ring(3) }
                    IconButton(icon: .sunMoon, tip: t("Ganti tampilan terang atau gelap"), size: 48) { control.switchAppearance() }
                        .overlay { ring(4) }
                        .opacity(control.isSwitching ? 0.4 : 1)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 124)
        .onAppear { model.keys.select(count: 5, open: press) }
        .onDisappear { control.forgetProblem() }
    }

    private func answer(_ now: Date) -> String {
        switch control.awake {
        case nil: t("Boleh tidur")
        case .open: t("Melek terus")
        default: t("Melek %@", Words.left(control.left(at: now)))
        }
    }

    private var lengths: some View {
        HStack(spacing: 6) {
            ForEach(Array(ControlModel.Length.allCases.enumerated()), id: \.element) { index, length in
                let on = control.awake == length
                Button { withAnimation(Motion.settle) { control.press(length) } } label: {
                    Group {
                        switch length {
                        case .half: Text(Fmt.duration(1800))
                        case .hour: Text(Fmt.duration(3600))
                        case .open: Icon(.infinity, size: 18)
                        }
                    }
                    .font(.awet(13, .semibold)).foregroundStyle(on ? Ink.onWater : Ink.text)
                    .frame(width: 48, height: 30)
                    .background(Capsule().fill(on ? Ink.text : Ink.tank))
                    .overlay { ring(index) }
                }
                .buttonStyle(PressStyle())
                .help(tip(length, on))
                .accessibilityLabel(tip(length, on))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if control.awake != nil {
                IconButton(icon: .x, tip: t("Boleh tidur lagi"), size: 30) { withAnimation(Motion.settle) { control.sleepAgain() } }
            }
        }
    }

    private func tip(_ length: ControlModel.Length, _ on: Bool) -> String {
        if on { return t("Boleh tidur lagi") }
        return length.seconds.map { t("Jaga Mac tetap melek %@", Words.span($0)) } ?? t("Jaga Mac tetap melek sampai dimatiin")
    }

    private func note(_ problem: ControlProblem) -> some View {
        HStack(spacing: 10) {
            Text(words(problem)).font(.awet(13, .medium)).foregroundStyle(Ink.text2).fixedSize(horizontal: false, vertical: true)
            if problem == .appearanceDenied { PillButton(title: t("Buka Setelan")) { control.openPrivacySettings() } }
        }
    }

    private func words(_ problem: ControlProblem) -> String {
        switch problem {
        case .awakeRefused: t("macOS nolak. Coba lagi bentar lagi.")
        case .screenRefused: t("Layarnya nggak bisa dimatiin.")
        case .appearanceDenied: t("Izin System Events dimatikan.")
        case .appearanceFailed: t("Tampilannya nggak bisa diganti.")
        }
    }

    @ViewBuilder
    private func ring(_ index: Int) -> some View {
        if model.keys.index == index { Capsule().stroke(Ink.water, lineWidth: 2) }
    }

    private func press(_ index: Int) {
        let lengths = ControlModel.Length.allCases
        if lengths.indices.contains(index) { control.press(lengths[index]) } else if index == 3 { control.turnScreenOff() } else { control.switchAppearance() }
    }
}
