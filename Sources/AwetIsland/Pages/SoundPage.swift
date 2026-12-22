import AwetCore
import AwetUI
import SwiftUI

struct SoundPage: View {
    let model: IslandModel
    private var sound: SoundModel { model.models.sound }

    var body: some View {
        Group {
            if let state = sound.state {
                if state.current == nil {
                    VStack(spacing: 14) {
                        IslandVessel(.volume2, size: 74, level: 0)
                        Text(t("Nggak ada speaker yang nyambung")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
                    }
                    .frame(maxWidth: .infinity)
                } else { ready(state) }
            } else {
                PageNote(text: t("Lagi baca suara..."))
            }
        }
        .frame(height: 174)
        .onAppear { model.keys.adjust(step: { sound.step($0) }, space: { sound.toggleMute() }) }
    }

    private func ready(_ state: SoundState) -> some View {
        HStack(spacing: 20) {
            PageHero(value: state.isMuted ? t("Senyap") : state.volume.map(Words.percent) ?? t("Nyala")) {
                IslandVessel(.volume2, size: 74, level: state.volume == nil && !state.isMuted ? 0.6 : sound.heard)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    SwitchedOffButton(
                        icon: .volume2, isOff: state.isMuted, tip: state.isMuted ? t("Nyalain suara") : t("Matiin suara"), action: sound.toggleMute)
                    if state.volume == nil {
                        Text(t("Volumenya diatur di perangkatnya")).font(.awet(13, .medium)).foregroundStyle(Ink.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        FloatPipe(share: sound.heard, label: t("Volume"), isLive: true) { sound.set(volume: $0) }
                    }
                    if let muted = state.isMicMuted {
                        SwitchedOffButton(icon: .mic, isOff: muted, tip: muted ? t("Nyalain mikrofon") : t("Matiin mikrofon"), action: sound.toggleMic)
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 40)
                PageList(model: model, items: state.outputs, visible: 3, takesKeys: false, open: sound.choose) { row($0, state) }
            }
        }
    }

    private func row(_ device: SoundDevice, _ state: SoundState) -> some View {
        let on = device.id == state.current
        return PageRow(title: device.name, tip: on ? t("Lagi dipakai") : t("Pindah ke %@", device.name), action: { sound.choose(device) }) {
            Icon(icon(device.kind), size: 18).foregroundStyle(on ? Ink.text : Ink.text2)
        } extra: {
            if on { Icon(.check, size: 18).foregroundStyle(Ink.water).frame(width: 24) }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func icon(_ kind: SoundDevice.Kind) -> IconName {
        switch kind {
        case .builtIn: .laptop
        case .screen: .monitor
        case .wireless, .other: .volume2
        }
    }
}

/// An icon with a stroke through it once the thing is off.
struct SwitchedOffButton: View {
    let icon: IconName
    let isOff: Bool
    let tip: String
    var size: CGFloat = 38
    let action: () -> Void

    var body: some View {
        IconButton(icon: icon, tip: tip, size: size, prominent: isOff, action: action)
            .overlay {
                if isOff {
                    let line = Path { path in
                        path.move(to: CGPoint(x: size * 0.3, y: size * 0.3))
                        path.addLine(to: CGPoint(x: size * 0.7, y: size * 0.7))
                    }
                    ZStack {
                        line.stroke(Ink.text, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        line.stroke(Ink.onLight, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}
