import AppKit
import AwetCore
import CoreLocation
import CoreWLAN

struct MacSurvey: Surveying {
    @MainActor func displays() async -> [DisplayInfo] {
        let top = CGDisplayBounds(CGMainDisplayID()).height
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
            let usable = screen.visibleFrame
            return DisplayInfo(
                reference: DisplayReference(id: CFUUIDCreateString(nil, uuid) as String, name: screen.localizedName), frame: CGDisplayBounds(number),
                // AppKit counts from the bottom of the main display, windows from its top.
                usable: CGRect(x: usable.minX, y: top - usable.maxY, width: usable.width, height: usable.height),
                isMain: number == CGMainDisplayID(), isBuiltIn: CGDisplayIsBuiltin(number) != 0)
        }
    }

    func disks() async -> [DiskReference] {
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeNameKey, .volumeIsInternalKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        return volumes.compactMap { url in
            guard url.path.hasPrefix("/Volumes/"), let values = try? url.resourceValues(forKeys: keys), values.volumeIsInternal != true else { return nil }
            let name = values.volumeName ?? url.lastPathComponent
            return DiskReference(id: values.volumeUUIDString ?? name, name: name)
        }
    }

    @MainActor func wifi() async -> WiFiReading {
        if let name = CWWiFiClient.shared().interface()?.ssid() { return .network(name) }
        let allowed = [.authorizedAlways, .authorized].contains(CLLocationManager().authorizationStatus)
        return allowed ? .off : .hidden
    }
}

/// Sleep, clock, displays, disks and Wi-Fi as one stream. Stops listening when the stream ends.
struct MacEvents: EventSource {
    @MainActor func events() -> AsyncStream<MacEvent> {
        AsyncStream { stream in
            let wifi = WiFiListener { stream.yield(.wifi) }
            let workspace = NSWorkspace.shared.notificationCenter, normal = NotificationCenter.default
            let wanted: [(NotificationCenter, Notification.Name, MacEvent)] = [
                (workspace, NSWorkspace.willSleepNotification, .willSleep), (workspace, NSWorkspace.didWakeNotification, .didWake),
                (workspace, NSWorkspace.didMountNotification, .disks), (workspace, NSWorkspace.didUnmountNotification, .disks),
                (workspace, NSWorkspace.didRenameVolumeNotification, .disks),
                (normal, NSApplication.didChangeScreenParametersNotification, .displays),
                (normal, .NSSystemClockDidChange, .clockChanged), (normal, .NSSystemTimeZoneDidChange, .clockChanged),
            ]
            let tokens = Tokens(wanted.map { center, name, event in
                (center, center.addObserver(forName: name, object: nil, queue: nil) { _ in stream.yield(event) })
            })
            stream.onTermination = { _ in
                tokens.remove()
                wifi.stop()
            }
        }
    }

    private struct Tokens: @unchecked Sendable {
        let all: [(NotificationCenter, NSObjectProtocol)]
        init(_ all: [(NotificationCenter, NSObjectProtocol)]) { self.all = all }
        func remove() { for (center, token) in all { center.removeObserver(token) } }
    }
}

private final class WiFiListener: NSObject, CWEventDelegate, @unchecked Sendable {
    private let client = CWWiFiClient()
    private let changed: @Sendable () -> Void
    init(_ changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        super.init()
        client.delegate = self
        try? client.startMonitoringEvent(with: .ssidDidChange)
        try? client.startMonitoringEvent(with: .linkDidChange)
    }
    func stop() { try? client.stopMonitoringAllEvents() }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
}
