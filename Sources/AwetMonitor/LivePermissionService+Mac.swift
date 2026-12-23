import AVFoundation
import AppKit
import ApplicationServices
import AwetCore
import CoreLocation
import EventKit
import UserNotifications

extension LivePermissionService.Mac {
    static func live() -> Self {
        let location = LocationQuestion()
        return Self(
            state: { await state($0, location: location) },
            freshlyAllowed: { permission in
                switch permission {
                case .screen: await ScreenRecording.isAllowedNow()
                case .disk: await CommandRunner.run("/usr/bin/head", ["-c", "1", FullDiskAccess.proof], timeout: 5).succeeded
                default: false
                }
            },
            question: { await ask($0, location: location) },
            openSettings: { NSWorkspace.shared.open(SystemSettingsDestination.permissionURL(for: $0)) },
            startSystemEvents: { await Automation.startSystemEvents() },
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
            automation: { await Automation.access(to: $0, asking: $1) },
            second: { try? await Task.sleep(for: .seconds(1)) },
            reopen: Reopening.run)
    }

    private static func state(_ permission: MacPermission, location: LocationQuestion) async -> PermissionState? {
        switch permission {
        case .disk: return FullDiskAccess.answer() == .given ? .granted : nil
        case .accessibility: return AXIsProcessTrusted() ? .granted : nil
        case .screen: return ScreenRecording.isAllowedHere ? .granted : nil
        case .automation: return nil
        case .notifications:
            guard let center = notificationCenter else { return .notAsked }
            switch await center.notificationSettings().authorizationStatus {
            case .authorized, .provisional: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .location: return location.state
        }
    }

    private static func ask(_ permission: MacPermission, location: LocationQuestion) async {
        switch permission {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screen: ScreenRecording.request()
        case .notifications: _ = try? await notificationCenter?.requestAuthorization(options: [.alert, .sound])
        case .calendar: _ = try? await EKEventStore().requestFullAccessToEvents()
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .location: await location.ask()
        case .disk, .automation: break
        }
    }

    /// The framework raises outside an app bundle, such as in a build run from a terminal.
    private static var notificationCenter: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil ? .current() : nil
    }
}

@MainActor
private final class LocationQuestion: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<Void, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    var state: PermissionState {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    func ask() async {
        guard state == .notAsked else { return }
        await withCheckedContinuation {
            waiting.append($0)
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            // Also sent once at the start, before anyone answered.
            guard state != .notAsked else { return }
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }
}

/// Quits, and lets a small shell start Awet again once this copy is gone: a second copy would hand over to this one.
enum Reopening {
    static let script = """
        pid=$1; shift; i=0
        while /bin/kill -0 "$pid" 2>/dev/null; do i=$((i+1)); [ $i -gt 150 ] && exit 1; /bin/sleep 0.1; done
        exec "$@"
        """

    static func waiting(for pid: Int32, then command: [String]) -> Process {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", script, "awet-reopen", "\(pid)"] + command
        return shell
    }

    @MainActor
    static func run() {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { return }
        let shell = waiting(for: ProcessInfo.processInfo.processIdentifier, then: ["/usr/bin/open", "-n", app.path])
        guard (try? shell.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
