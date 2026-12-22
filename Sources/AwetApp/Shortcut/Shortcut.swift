import AppKit
import Carbon.HIToolbox

/// A key with its modifiers, as the Settings screen records it from a key press.
public struct Shortcut: Equatable, Sendable {
    public var keyCode: Int
    public var modifiers: NSEvent.ModifierFlags
    private static let allowed: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    public init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.allowed)
    }

    var carbonModifiers: Int {
        var result = 0
        if modifiers.contains(.command) { result |= cmdKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        return result
    }

    init(keyCode: Int, carbonModifiers: Int) {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & cmdKey != 0 { flags.insert(.command) }
        if carbonModifiers & optionKey != 0 { flags.insert(.option) }
        if carbonModifiers & controlKey != 0 { flags.insert(.control) }
        if carbonModifiers & shiftKey != 0 { flags.insert(.shift) }
        self.init(keyCode: keyCode, modifiers: flags)
    }

    /// The form kept in UserDefaults.
    var stored: String { "\(keyCode):\(carbonModifiers)" }

    init?(stored: String) {
        let parts = stored.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: parts[0], carbonModifiers: parts[1])
    }
}

public enum ShortcutResult: Equatable, Sendable {
    case set
    /// Needs Command, Option or Control.
    case needsModifier
    /// Command with a letter nearly every app uses, such as copy or quit.
    case usedByApps
    case usedByMacOS
    /// macOS refused to register it.
    case taken
}

@MainActor
protocol HotKeyRegistering: AnyObject {
    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool
    func unregister()
}

/// The global shortcut that opens Awet. Off until the user records one.
@MainActor
public final class OpenShortcut {
    static let key = "shortcut.open"
    /// A, S, H, Z, X, C, V, Q, W, T, O, P, N, M, F and Tab.
    private static let commonKeys: Set<Int> = [0, 1, 4, 6, 7, 8, 9, 12, 13, 17, 31, 35, 45, 46, 3, 48]

    private let defaults: UserDefaults
    private let registrar: any HotKeyRegistering
    private let systemShortcuts: () -> [Shortcut]
    private let action: @MainActor () -> Void
    public private(set) var current: Shortcut?

    init(
        defaults: UserDefaults = .standard, registrar: any HotKeyRegistering,
        systemShortcuts: @escaping () -> [Shortcut], action: @escaping @MainActor () -> Void
    ) {
        self.defaults = defaults
        self.registrar = registrar
        self.systemShortcuts = systemShortcuts
        self.action = action
    }

    /// Registers what UserDefaults holds now; also call it after that value changed elsewhere.
    public func reload() {
        let wanted = defaults.string(forKey: Self.key).flatMap(Shortcut.init(stored:))
        guard wanted != current else { return }
        registrar.unregister()
        current = wanted.flatMap { registrar.register($0, action: action) ? $0 : nil }
    }

    /// Keeps the shortcut that works now when the new one is refused.
    public func set(_ shortcut: Shortcut) -> ShortcutResult {
        guard !shortcut.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .needsModifier }
        if shortcut.modifiers == .command, Self.commonKeys.contains(shortcut.keyCode) { return .usedByApps }
        if systemShortcuts().contains(shortcut) { return .usedByMacOS }
        let before = current
        registrar.unregister()
        guard registrar.register(shortcut, action: action) else {
            current = before.flatMap { registrar.register($0, action: action) ? $0 : nil }
            return .taken
        }
        current = shortcut
        defaults.set(shortcut.stored, forKey: Self.key)
        return .set
    }

    public func clear() {
        registrar.unregister()
        current = nil
        defaults.removeObject(forKey: Self.key)
    }

    /// Lets go of the key without forgetting it.
    func suspend() {
        registrar.unregister()
        current = nil
    }
}
