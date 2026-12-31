import AppKit
import CoreLocation
import CoreWLAN

extension AirWatch {
    /// The real Mac: its Wi-Fi, its location and the real weather service.
    convenience init(defaults: UserDefaults = .standard) {
        let session = URLSession(configuration: Weather.configuration)
        self.init(
            defaults: defaults, surroundings: MacAir(), now: Date.init,
            after: { seconds, action in
                let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
                // Wall time, so that an hour asleep counts.
                DispatchQueue.main.asyncAfter(wallDeadline: .now() + seconds, execute: work)
                return { work.cancel() }
            },
            send: { request, done in
                let task = session.dataTask(with: request) { data, response, _ in
                    let good = (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
                    DispatchQueue.main.async { MainActor.assumeIsolated { done(good) } }
                }
                task.resume()
                return { task.cancel() }
            })
    }
}

/// Listens to Wi-Fi events; nothing is polled.
@MainActor
private final class MacAir: NSObject, AirSurroundings, CLLocationManagerDelegate, CWEventDelegate {
    var onNetworkChange: (() -> Void)?
    var onPermissionChange: (() -> Void)?
    private let location = CLLocationManager()
    private let client = CWWiFiClient()
    private var answer: (@MainActor ((latitude: Double, longitude: Double)?) -> Void)?

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyKilometer
        client.delegate = self
        try? client.startMonitoringEvent(with: .ssidDidChange)
        try? client.startMonitoringEvent(with: .linkDidChange)
    }

    var wifi: String? { client.interface()?.ssid() }

    var permission: AirPermission {
        switch location.authorizationStatus {
        case .authorizedAlways, .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    func locate(_ answer: @escaping @MainActor ((latitude: Double, longitude: Double)?) -> Void) {
        self.answer = answer
        location.requestLocation()
    }

    func stopLocating() {
        guard answer != nil else { return }
        answer = nil
        location.stopUpdatingLocation()
    }

    func askPermission() { location.requestWhenInUseAuthorization() }

    func openLocationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") else { return }
        NSWorkspace.shared.open(url)
    }

    private func finish(_ spot: (latitude: Double, longitude: Double)?) {
        let waiting = answer
        answer = nil
        waiting?(spot)
    }

    // Core Location calls on the thread that made the manager, the main one.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let spot = locations.last.map { ($0.coordinate.latitude, $0.coordinate.longitude) }
        MainActor.assumeIsolated { finish(spot) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated { finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { onPermissionChange?() }
    }

    nonisolated func ssidDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    nonisolated func linkDidChangeForWiFiInterface(withName interfaceName: String) { changed() }

    private nonisolated func changed() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onNetworkChange?() } }
    }
}
