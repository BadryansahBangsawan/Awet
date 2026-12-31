import AppKit
import Observation

struct SoundDevice: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case builtIn, wireless, screen, other }
    var id: UInt32
    var name: String
    var kind: Kind
}

struct SoundState: Equatable, Sendable {
    var outputs: [SoundDevice] = []
    var current: UInt32?
    /// 0...1. nil when the device keeps its volume to itself, like many screens.
    var volume: Double?
    var isMuted = false
    /// nil when there is no microphone, or it cannot be muted.
    var isMicMuted: Bool?
}

enum SoundCommand: Equatable, Sendable { case volume(Double), mute(Bool), micMute(Bool), output(UInt32) }

protocol SoundSource: Sendable {
    func read() async -> SoundState
    func send(_ command: SoundCommand) async
    /// Calls back after every change until the token is released.
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject
}

@MainActor
@Observable
final class SoundModel: PageFeed {
    private(set) var state: SoundState?
    /// The volume changed somewhere else, such as on the keys of the Mac: what the ears get now, 0...1.
    @ObservationIgnored var onVolume: (Double) -> Void = { _ in }
    @ObservationIgnored private let source: any SoundSource
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var sending = false
    /// The first reading tells how it is, not that something changed.
    @ObservationIgnored private var isFirst = true
    /// While the hand moves only the newest volume matters.
    @ObservationIgnored private var nextVolume: Double?

    init(source: any SoundSource = CoreAudioSource(), fixed: SoundState? = nil) {
        self.source = source
        state = fixed
    }

    var isListening: Bool { token != nil }
    /// What the ears get: nothing while muted.
    var heard: Double { state.map { $0.isMuted ? 0 : $0.volume ?? 0 } ?? 0 }

    func start() {
        guard token == nil else { return }
        isFirst = true
        token = source.watch { [weak self] in Task { @MainActor in self?.refresh() } }
        refresh()
    }

    func stop() {
        token = nil
        reading?.cancel()
    }

    private func refresh() {
        guard isListening, !sending else { return }
        reading?.cancel()
        reading = Task { [weak self, source] in
            let state = await source.read()
            guard !Task.isCancelled, let self, !self.sending else { return }
            let before = self.isFirst ? nil : self.state
            self.isFirst = false
            self.state = state
            if self.isListening, Self.isLouderOrSofter(before, state) { self.onVolume(self.heard) }
        }
    }

    /// Another device has its own volume; moving to it is not a change of volume.
    static func isLouderOrSofter(_ before: SoundState?, _ now: SoundState) -> Bool {
        guard let before, before.current == now.current, now.volume != nil || before.isMuted != now.isMuted else { return false }
        return before.isMuted != now.isMuted || abs((before.volume ?? 0) - (now.volume ?? 0)) > 0.004
    }

    func set(volume: Double) {
        guard state?.volume != nil else { return }
        let volume = min(max(volume, 0), 1)
        state?.volume = volume
        if volume > 0, state?.isMuted == true { send(.mute(false)) }
        nextVolume = volume
        guard !sending else { return }
        run()
    }

    func step(_ distance: Int) {
        guard let volume = state?.volume else { return }
        // Sixteen steps, like the keys of the Mac.
        set(volume: ((volume * 16).rounded() + Double(distance)) / 16)
    }

    func toggleMute() { if let state { send(.mute(!state.isMuted)) } }
    func toggleMic() { if let muted = state?.isMicMuted { send(.micMute(!muted)) } }
    func choose(_ device: SoundDevice) { if device.id != state?.current { send(.output(device.id)) } }

    private func send(_ command: SoundCommand) {
        switch command {
        case .mute(let on): state?.isMuted = on
        case .micMute(let on): state?.isMicMuted = on
        case .output(let id): state?.current = id
        case .volume: break
        }
        Task { [weak self, source] in
            await source.send(command)
            // The device has the last word: this corrects what was shown at once.
            self?.refresh()
        }
    }

    private func run() {
        sending = true
        Task { [weak self, source] in
            while let volume = self?.takeVolume() { await source.send(.volume(volume)) }
            self?.sending = false
            self?.refresh()
        }
    }

    private func takeVolume() -> Double? {
        defer { nextVolume = nil }
        return nextVolume
    }
}
