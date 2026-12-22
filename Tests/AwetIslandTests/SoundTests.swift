import Foundation
import Testing
@testable import AwetIsland

/// Behaves like a device: it keeps what it is told, unless it refuses.
final class FakeSound: SoundSource, @unchecked Sendable {
    private let lock = NSLock()
    private var held = SoundState(
        outputs: [SoundDevice(id: 1, name: "Speaker", kind: .builtIn), SoundDevice(id: 2, name: "TWS", kind: .wireless)], current: 1, volume: 0.5,
        isMicMuted: false)
    private var sent: [SoundCommand] = []
    var refuses = false
    private(set) weak var token: AnyObject?
    var changed: (@Sendable () -> Void)?

    var state: SoundState {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
    var commands: [SoundCommand] { lock.withLock { sent } }

    func read() async -> SoundState { state }
    func send(_ command: SoundCommand) async {
        try? await Task.sleep(for: .milliseconds(10))
        lock.withLock {
            sent.append(command)
            guard !refuses else { return }
            switch command {
            case .volume(let share): held.volume = share
            case .mute(let on): held.isMuted = on
            case .micMute(let on): held.isMicMuted = on
            case .output(let id): held.current = id
            }
        }
    }
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        self.changed = changed
        let made = NSObject()
        token = made
        return made
    }
}

@MainActor
struct SoundTests {
    private let source = FakeSound()
    private let sound: SoundModel

    init() { sound = SoundModel(source: source) }

    private func open() async {
        sound.start()
        await until { sound.state != nil }
    }

    @Test func aDragSendsTheLastPlaceNotEveryOne() async {
        await open()
        for i in 1...40 { sound.set(volume: Double(i) / 100) }
        #expect(sound.state?.volume == 0.4)
        await until { source.state.volume == 0.4 }
        #expect(source.state.volume == 0.4)
        #expect(source.commands.count <= 3)
    }

    @Test func movingTheVolumeEndsMute() async {
        source.state.isMuted = true
        await open()
        #expect(sound.heard == 0)
        sound.step(1)
        await until { !source.state.isMuted && source.state.volume == 0.5625 }
        #expect(source.state.volume == 0.5625)
        #expect(!source.state.isMuted)
    }

    @Test func aDeviceThatRefusesIsShownAsItIs() async {
        source.refuses = true
        await open()
        sound.toggleMic()
        #expect(sound.state?.isMicMuted == true)
        await until { sound.state?.isMicMuted == false }
        #expect(sound.state?.isMicMuted == false)
    }

    @Test func aScreenWithoutVolumeGetsNone() async {
        source.state.volume = nil
        await open()
        sound.step(1)
        sound.set(volume: 0.3)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(source.commands.isEmpty)
    }

    @Test func choosesAnotherOutputOnce() async {
        await open()
        sound.choose(source.state.outputs[0])
        sound.choose(source.state.outputs[1])
        await until { source.state.current == 2 }
        #expect(source.commands == [.output(2)])
    }

    @Test func followsTheKeysOfTheMacUntilItStops() async {
        await open()
        source.state.volume = 0.9
        source.changed?()
        await until { sound.state?.volume == 0.9 }
        #expect(sound.state?.volume == 0.9)
        sound.stop()
        #expect(source.token == nil)
        source.state.volume = 0.1
        source.changed?()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(sound.state?.volume == 0.9)
    }
}
