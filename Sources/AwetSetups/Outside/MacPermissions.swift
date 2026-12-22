import AppKit
import ApplicationServices
import AwetCore
import CoreLocation

@MainActor
final class MacPermissions: NSObject, PermissionDesk, CLLocationManagerDelegate {
    var onChange: (() -> Void)?
    private let location = CLLocationManager()

    override init() {
        super.init()
        location.delegate = self
        // Sent by macOS when the Accessibility list changes. The answer is ready a moment later.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(accessibilityChanged), name: Notification.Name("com.apple.accessibility.api"), object: nil)
    }

    @objc private func accessibilityChanged() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            self?.onChange?()
        }
    }

    func state(of permission: SetupPermission, askedBefore: Bool) -> PermissionState {
        switch permission {
        case .accessibility: AXIsProcessTrusted() ? .granted : askedBefore ? .denied : .notAsked
        case .location:
            switch location.authorizationStatus {
            case .authorizedAlways, .authorized: .granted
            case .notDetermined: .notAsked
            default: .denied
            }
        }
    }

    func request(_ permission: SetupPermission, askedBefore: Bool) {
        switch permission {
        case .accessibility where !askedBefore:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .accessibility: openSettings("Privacy_Accessibility")
        case .location where location.authorizationStatus == .notDetermined: location.requestWhenInUseAuthorization()
        case .location: openSettings("Privacy_LocationServices")
        }
    }

    private func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.onChange?() }
    }
}
