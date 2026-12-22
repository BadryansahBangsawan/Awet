import ApplicationServices
import AwetCore

/// One window of another app. macOS lets several threads use it.
struct WindowHandle: @unchecked Sendable, Equatable {
    let element: AXUIElement
    static func == (a: WindowHandle, b: WindowHandle) -> Bool { CFEqual(a.element, b.element) }
}

struct AccessibilityWindows: WindowControl {
    func windows(of pid: Int32) async -> [WindowInfo] {
        let app = AXUIElementCreateApplication(pid)
        // An app that hangs must not hold up the switch.
        AXUIElementSetMessagingTimeout(app, 1)
        guard let list = value(kAXWindowsAttribute, of: app) as? [AXUIElement] else { return [] }
        return list.compactMap { window in
            AXUIElementSetMessagingTimeout(window, 1)
            guard value(kAXSubroleAttribute, of: window) as? String == kAXStandardWindowSubrole,
                value(kAXMinimizedAttribute, of: window) as? Bool != true, value("AXFullScreen", of: window) as? Bool != true,
                let frame = frame(of: window) else { return nil }
            return WindowInfo(title: value(kAXTitleAttribute, of: window) as? String ?? "", frame: frame, handle: WindowHandle(element: window))
        }
    }

    func move(_ window: WindowInfo, of pid: Int32, to frame: CGRect) async -> CGRect? {
        guard let element = window.handle?.element else { return nil }
        var origin = frame.origin, size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return nil }
        // The first move brings it to the right display, where the size then fits; growing can push it away again.
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        return self.frame(of: element)
    }

    private func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var found: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        guard let position = value(kAXPositionAttribute, of: window), CFGetTypeID(position) == AXValueGetTypeID(),
            let extent = value(kAXSizeAttribute, of: window), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
