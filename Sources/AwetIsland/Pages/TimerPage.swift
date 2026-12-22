import AwetCore
import AwetUI
import SwiftUI

struct TimerPage: View {
    let model: IslandModel
    private var timer: TimerModel { model.timer }

    var body: some View {
        Ticking(model: model, every: timer.isRunning ? 1 : 3600) { now in
            let left = timer.left(at: now)
            HStack(spacing: 20) {
                IslandVessel(.timer, size: 96, level: timer.isActive ? left / max(1, timer.length) : min(1, Double(timer.minutes) / 60))
                VStack(alignment: .leading, spacing: 8) {
                    Text(clock(left)).font(.awet(44, .semibold)).foregroundStyle(Ink.text)
                        .contentTransition(.numericText(countsDown: true))
                        .accessibilityLabel(Words.span(left))
                    if !timer.isActive { presets }
                }
                Spacer(minLength: 0)
                buttons
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 124)
    }

    private var presets: some View {
        HStack(spacing: 6) {
            ForEach([5, 15, 25, 50], id: \.self) { minutes in
                let on = timer.minutes == minutes
                Button { withAnimation(Motion.settle) { timer.minutes = minutes } } label: {
                    Text("\(minutes)").font(.awet(13, .semibold)).foregroundStyle(on ? Ink.onWater : Ink.text)
                        .frame(width: 38, height: 28)
                        .background(Capsule().fill(on ? Ink.text : Ink.tank))
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(t("%d menit", minutes))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 8) {
            if timer.isActive {
                IconButton(icon: .rotateCcw, tip: t("Ulang dari awal")) { timer.reset() }
            } else {
                IconButton(icon: .minus, tip: t("Kurangi semenit"), size: 34) { timer.change(by: -1) }
                IconButton(icon: .plus, tip: t("Tambah semenit"), size: 34) { timer.change(by: 1) }
            }
            IconButton(
                icon: timer.isRunning ? .pause : .play, tip: timer.isRunning ? t("Jeda") : t("Mulai"), size: 48, prominent: true
            ) { timer.isRunning ? timer.pause() : timer.start() }
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let all = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", all / 60, all % 60)
    }
}
