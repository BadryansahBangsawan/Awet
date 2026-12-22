import AppKit
import Carbon.HIToolbox

/// `RegisterEventHotKey`: a system-wide key that needs no permission.
@MainActor
final class CarbonHotKey: HotKeyRegistering {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (@MainActor () -> Void)?
    /// "AWET"
    private static let signature: OSType = 0x4157_4554

    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        self.action = action
        installHandler()
        var made: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), UInt32(shortcut.carbonModifiers), EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(), 0, &made)
        guard status == noErr else { return false }
        key = made
        return true
    }

    func unregister() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The object lives as long as the app, so the unretained pointer stays valid.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return noErr }
            let hotKey = Unmanaged<CarbonHotKey>.fromOpaque(pointer).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// The shortcuts macOS itself holds, as set in System Settings.
    static func systemShortcuts() -> [Shortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return all.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return Shortcut(keyCode: code, carbonModifiers: modifiers)
        }
    }
}
