import AppKit
import AwetCore
import Carbon.HIToolbox
import Observation

/// Registers global shortcuts. Carbon hot keys work in the background and need no permission.
@MainActor
public protocol HotKeyRegistrar: AnyObject {
    var onPress: (UInt32) -> Void { get set }
    func register(_ shortcut: SetupShortcut, id: UInt32) -> Bool
    func unregisterAll()
}

/// Keeps the registered shortcuts equal to the ones in the setups.
@MainActor
@Observable
public final class SetupHotKeys {
    /// Set by the app. Screens ask it to pause while they record; snapshots and tests have none.
    public static var shared: SetupHotKeys?

    /// Setups whose shortcut macOS refused.
    public private(set) var refused: Set<UUID> = []
    @ObservationIgnored private let registrar: any HotKeyRegistrar
    @ObservationIgnored private var ids: [UInt32: UUID] = [:]
    @ObservationIgnored private var wanted: [(UUID, SetupShortcut)] = []
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored public var onPress: (UUID) -> Void = { _ in }
    /// Opens and closes the island. One registrar for all: a second one would swallow the presses of the first.
    public static let islandShortcut = SetupShortcut(
        keyCode: 34, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, label: "⌃⌥⌘I")
    private static let islandNumber: UInt32 = 1_000_000
    /// macOS refused it, mostly because a setup has the same one.
    public private(set) var isIslandRefused = false
    @ObservationIgnored private var hasIsland = false
    @ObservationIgnored public var onIsland: () -> Void = {}

    public init(registrar: any HotKeyRegistrar) {
        self.registrar = registrar
        registrar.onPress = { [weak self] number in
            guard let self else { return }
            if number == Self.islandNumber { return self.onIsland() }
            guard let id = self.ids[number] else { return }
            self.onPress(id)
        }
    }

    public convenience init() { self.init(registrar: CarbonHotKeys()) }

    public func sync(_ setups: [WorkSetup]) {
        let new = setups.compactMap { setup in setup.shortcut.map { (setup.id, $0) } }
        guard !new.elementsEqual(wanted, by: ==) else { return }
        wanted = new
        if !isPaused { registerAll() }
    }

    public func setIsland(_ on: Bool) {
        guard on != hasIsland else { return }
        hasIsland = on
        if !isPaused { registerAll() }
    }

    /// While a new shortcut is recorded the old ones must not fire.
    public func pause() {
        isPaused = true
        registrar.unregisterAll()
    }

    public func resume() {
        isPaused = false
        registerAll()
    }

    private func registerAll() {
        registrar.unregisterAll()
        ids = [:]
        var bad: Set<UUID> = []
        for (index, (id, shortcut)) in wanted.enumerated() {
            let number = UInt32(index + 1)
            if registrar.register(shortcut, id: number) { ids[number] = id } else { bad.insert(id) }
        }
        refused = bad
        // The setups come first: the user chose those keys.
        isIslandRefused = hasIsland && !registrar.register(Self.islandShortcut, id: Self.islandNumber)
    }

    /// Shortcuts macOS itself uses, such as Spotlight.
    public static var systemShortcuts: [SetupShortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let found = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return found.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int
            else { return nil }
            var flags: NSEvent.ModifierFlags = []
            if modifiers & cmdKey != 0 { flags.insert(.command) }
            if modifiers & optionKey != 0 { flags.insert(.option) }
            if modifiers & controlKey != 0 { flags.insert(.control) }
            if modifiers & shiftKey != 0 { flags.insert(.shift) }
            return SetupShortcut(keyCode: UInt16(truncatingIfNeeded: code), modifiers: flags.rawValue, label: "")
        }
    }

    /// The shortcut a key press would make, or nil without ⌘, ⌥ or ⌃.
    public static func shortcut(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String) -> SetupShortcut? {
        let flags = flags.intersection([.command, .option, .control, .shift])
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let names: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3",
            118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        let key = names[keyCode] ?? characters.uppercased()
        guard !key.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return SetupShortcut(keyCode: keyCode, modifiers: flags.rawValue, label: marks.filter { flags.contains($0.0) }.map(\.1).joined() + key)
    }
}

@MainActor
final class CarbonHotKeys: HotKeyRegistrar {
    var onPress: (UInt32) -> Void = { _ in }
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    func register(_ shortcut: SetupShortcut, id: UInt32) -> Bool {
        install()
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        var key: EventHotKeyRef?
        // "AWET"
        let name = EventHotKeyID(signature: 0x4157_4554, id: id)
        guard RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), name, GetApplicationEventTarget(), 0, &key) == noErr,
            let key
        else { return false }
        keys.append(key)
        return true
    }

    func unregisterAll() {
        keys.forEach { UnregisterEventHotKey($0) }
        keys = []
    }

    /// The object lives as long as the app, so the handler may keep a plain pointer to it.
    private func install() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var name = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &name)
                guard status == noErr, let context else { return status }
                let number = name.id
                let address = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
                    Unmanaged<CarbonHotKeys>.fromOpaque(pointer).takeUnretainedValue().onPress(number)
                }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
