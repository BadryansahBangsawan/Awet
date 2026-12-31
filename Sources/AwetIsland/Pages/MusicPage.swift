import AwetCore
import AwetUI
import SwiftUI

struct MusicPage: View {
    let model: IslandModel
    private var music: MusicModel { model.music }

    var body: some View {
        Group {
            switch music.state {
            case .playing(let track): player(track)
            case nil: PageNote(text: t("Lagi nyari lagunya..."))
            case .noApp: PageNote(text: t("Buka Spotify atau Music dulu, nanti lagunya muncul di sini."))
            case .nothingPlaying(let app): PageNote(text: t("%@ lagi diam.", app.name), button: t("Cek lagi")) { music.refresh() }
            case .needsPermission(let app):
                PageNote(text: t("Awet butuh izin macOS buat lihat lagu di %@.", app.name), button: t("Minta izin")) {
                    music.refresh(askPermission: true)
                }
            case .denied(let app):
                PageNote(text: t("Izin buat %@ dimatikan. Nyalain di Setelan, bagian Otomasi.", app.name), button: t("Buka Setelan")) {
                    music.openPrivacySettings()
                }
            case .failed(let app):
                PageNote(text: t("%@ nggak jawab.", app.name), button: t("Coba lagi")) { music.refresh() }
            }
        }
        .frame(height: 154, alignment: .center)
    }

    private func player(_ track: Track) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                FloatingMark(app: track.app)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.awet(18, .semibold)).foregroundStyle(Ink.text)
                    Text(track.artist).font(.awet(13, .medium)).foregroundStyle(Ink.text2)
                    if model.services.preferences.lyrics { words(track) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Bars(playing: track.isPlaying)
            }
            .frame(height: 84)
            Ticking(model: model, every: 1) { now in
                FloatPipe(share: track.length > 0 ? track.position(at: now) / track.length : 0, label: t("Posisi lagu")) {
                    music.send(.seek($0 * track.length))
                }
            }
            .padding(.top, 8)
            HStack(spacing: 14) {
                if let on = track.isShuffled {
                    choice(.shuffle, on ? t("Matiin acak") : t("Acak lagunya"), isOn: on) { music.send(.shuffle(!on)) }
                }
                IconButton(icon: .skipBack, tip: t("Lagu sebelumnya"), size: 36) { music.send(.previous) }
                IconButton(icon: track.isPlaying ? .pause : .play, tip: track.isPlaying ? t("Jeda") : t("Putar"), size: 44) {
                    music.send(.playPause)
                }
                IconButton(icon: .skipForward, tip: t("Lagu berikutnya"), size: 36) { music.send(.next) }
                if let how = track.repeats {
                    choice(how == .one ? .repeat1 : .repeat, tip(how), isOn: how != .off) { music.send(.repeats(how.next(in: track.app))) }
                }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { lyricsSwitch }
        }
        .onAppear { follow(track) }
        .onChange(of: "\(track.title)\n\(track.artist)") { follow(track) }
        .onChange(of: model.services.preferences.lyrics) { follow(track) }
    }

    private func follow(_ track: Track) { model.models.lyrics.follow(model.services.preferences.lyrics ? track : nil) }

    /// The line that is sung now, or why there is none.
    private func words(_ track: Track) -> some View {
        Group {
            switch model.models.lyrics.state {
            case .ready(let lyrics): Ticking(model: model, every: 0.5) { Text(lyrics.line(at: track.position(at: $0))) }
            case .looking: Text(t("Lagi nyari liriknya..."))
            case .missing: Text(t("Liriknya nggak ada"))
            case .failed: Text(t("Liriknya nggak kebaca"))
            case .off: Text(verbatim: "")
            }
        }
        .font(.awet(13, .semibold)).foregroundStyle(Ink.water).minimumScaleFactor(0.8)
    }

    /// Says before the first click where the title goes.
    private var lyricsSwitch: some View {
        let preferences = model.services.preferences
        return choice(
            .fileText, preferences.lyrics ? t("Matiin lirik") : t("Lirik: judul, artis, dan durasi lagunya dikirim ke lrclib.net"), isOn: preferences.lyrics
        ) { preferences.lyrics.toggle() }
    }

    private func choice(_ icon: IconName, _ tip: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        IconButton(icon: icon, tip: tip, size: 32, action: action)
            .opacity(isOn ? 1 : 0.45)
            .overlay(alignment: .bottom) { if isOn { Circle().fill(Ink.water).frame(width: 4, height: 4) } }
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func tip(_ how: SongRepeat) -> String {
        switch how {
        case .off: t("Ulangi semua")
        case .all: t("Ulang semua lagi nyala")
        case .one: t("Ulang satu lagu lagi nyala")
        }
    }
}

/// The player's mark afloat in a jar.
private struct FloatingMark: View {
    let app: MusicApp
    var body: some View {
        ZStack {
            IslandVessel(.toples, size: 84, level: 0.58)
            Group {
                if app == .spotify { BrandMark.spotify.view(42) } else {
                    Icon(.music, size: 30).foregroundStyle(Ink.text).frame(width: 42, height: 42)
                        .background(Circle().fill(Color(hex: 0xFA2D48)))
                }
            }
            .offset(y: -3)
            WaterShape(level: 0.44, wave: 1.8, flipped: true, top: 0.04, bottom: 0.04).fill(Ink.water.opacity(0.55))
                .mask { Canvas { context, _ in VesselDrawing(.toples, size: 84).solid(in: context, body: .white, detail: .white) } }
        }
        .frame(width: 84, height: 84)
    }
}

/// Shows that music plays. It does not measure sound, so it stands still when the song is paused.
private struct Bars: View {
    let playing: Bool
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let rest: [Double] = [22, 44, 30, 52, 18, 38]

    var body: some View {
        if playing, !isStill, !reduceMotion {
            TimelineView(.periodic(from: .now, by: 0.25)) { time in
                let t = time.date.timeIntervalSinceReferenceDate
                bars { 12 + 40 * abs(sin(t * (1.7 + Double($0) * 0.43) + Double($0) * 1.9)) }
                    .animation(.linear(duration: 0.25), value: time.date)
            }
        } else {
            bars { playing || isStill ? Self.rest[$0] : 8 }
        }
    }

    private func bars(_ height: @escaping (Int) -> Double) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<6, id: \.self) { Capsule().fill(Ink.water).frame(width: 7, height: height($0)) }
        }
        .frame(height: 56, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
