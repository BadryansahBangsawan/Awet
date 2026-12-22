import AudioToolbox
import CoreAudio
import Foundation

/// Volume, mute and devices through CoreAudio. Needs no permission: it never opens the microphone.
struct CoreAudioSource: SoundSource {
    private static let queue = DispatchQueue(label: "awet.sound", qos: .userInitiated)

    func read() async -> SoundState {
        await withCheckedContinuation { done in Self.queue.async { done.resume(returning: Self.state()) } }
    }

    func send(_ command: SoundCommand) async {
        await withCheckedContinuation { done in
            Self.queue.async {
                Self.apply(command)
                done.resume()
            }
        }
    }

    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject { SoundToken(queue: Self.queue, changed) }

    // MARK: values

    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let output = Property(kAudioHardwarePropertyDefaultOutputDevice)
    static let input = Property(kAudioHardwarePropertyDefaultInputDevice)
    static let devices = Property(kAudioHardwarePropertyDevices)
    static let volume = Property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    static let mute = Property(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    static let micMute = Property(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)

    private static func state() -> SoundState {
        var state = SoundState()
        state.outputs = all().filter(canPlay).map { SoundDevice(id: $0, name: name($0), kind: kind($0)) }
        if let device = output.id(of: system) {
            state.current = device
            if volume.isSettable(on: device) { state.volume = volume.get(from: device, Float32(0)).map(Double.init) }
            state.isMuted = mute.get(from: device, UInt32(0)) == 1
        }
        if let mic = input.id(of: system), micMute.isSettable(on: mic) { state.isMicMuted = micMute.get(from: mic, UInt32(0)) == 1 }
        return state
    }

    private static func apply(_ command: SoundCommand) {
        switch command {
        case .volume(let share): if let device = output.id(of: system) { volume.set(Float32(share), on: device) }
        case .mute(let on): if let device = output.id(of: system) { mute.set(UInt32(on ? 1 : 0), on: device) }
        case .micMute(let on): if let mic = input.id(of: system) { micMute.set(UInt32(on ? 1 : 0), on: mic) }
        case .output(let id): output.set(id, on: system)
        }
    }

    private static func all() -> [AudioObjectID] {
        var address = devices.address, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func canPlay(_ device: AudioObjectID) -> Bool {
        Property(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput).get(from: device, UInt32(0)) == 1
    }

    private static func name(_ device: AudioObjectID) -> String {
        var address = Property(kAudioObjectPropertyName).address
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "" }
        return name.takeRetainedValue() as String
    }

    private static func kind(_ device: AudioObjectID) -> SoundDevice.Kind {
        switch Property(kAudioDevicePropertyTransportType).get(from: device, UInt32(0)) {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .wireless
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeAirPlay: .screen
        default: .other
        }
    }

    struct Property {
        var address: AudioObjectPropertyAddress
        init(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
            address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }

        func get<Value: BitwiseCopyable>(from object: AudioObjectID, _ empty: Value) -> Value? {
            var address = address, value = empty, size = UInt32(MemoryLayout<Value>.size)
            guard AudioObjectHasProperty(object, &address),
                AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
            else { return nil }
            return value
        }

        func id(of object: AudioObjectID) -> AudioObjectID? { get(from: object, AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 } }

        func isSettable(on object: AudioObjectID) -> Bool {
            var address = address, answer: DarwinBoolean = false
            return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &answer) == noErr && answer.boolValue
        }

        func set<Value: BitwiseCopyable>(_ value: Value, on object: AudioObjectID) {
            var address = address, value = value
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value)
        }
    }
}

/// Listens to the system and to the two devices in use, and moves along when another one is chosen.
private final class SoundToken {
    private let state: Listening
    init(queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void) {
        state = Listening(queue: queue, changed)
        queue.async { [state] in state.begin() }
    }
    deinit {
        let state = state
        state.queue.async { state.end() }
    }

    /// Touched only on `queue`.
    private final class Listening: @unchecked Sendable {
        private typealias Listener = (object: AudioObjectID, property: CoreAudioSource.Property, block: AudioObjectPropertyListenerBlock)
        let queue: DispatchQueue
        private let changed: @Sendable () -> Void
        private var system: [Listener] = []
        private var devices: [Listener] = []
        private var isOver = false

        init(queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void) { (self.queue, self.changed) = (queue, changed) }

        func begin() {
            guard !isOver else { return }
            system = [CoreAudioSource.output, CoreAudioSource.input, CoreAudioSource.devices].compactMap { property in
                add(CoreAudioSource.system, property) { [weak self] in
                    self?.followDevices()
                    self?.changed()
                }
            }
            followDevices()
        }

        func end() {
            isOver = true
            (system + devices).forEach(remove)
            (system, devices) = ([], [])
        }

        private func followDevices() {
            guard !isOver else { return }
            devices.forEach(remove)
            devices = []
            let changed = changed
            if let device = CoreAudioSource.output.id(of: CoreAudioSource.system) {
                devices += [CoreAudioSource.volume, CoreAudioSource.mute].compactMap { add(device, $0) { changed() } }
            }
            if let mic = CoreAudioSource.input.id(of: CoreAudioSource.system) {
                devices += [CoreAudioSource.micMute].compactMap { add(mic, $0) { changed() } }
            }
        }

        private func add(_ object: AudioObjectID, _ property: CoreAudioSource.Property, _ run: @escaping () -> Void) -> Listener? {
            var address = property.address
            let block: AudioObjectPropertyListenerBlock = { _, _ in run() }
            guard AudioObjectAddPropertyListenerBlock(object, &address, queue, block) == noErr else { return nil }
            return (object, property, block)
        }

        private func remove(_ listener: Listener) {
            var address = listener.property.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, queue, listener.block)
        }
    }
}
