import AwetCore
import Foundation

enum AirPermission { case notAsked, allowed, denied }

/// What AirWatch needs from the Mac.
@MainActor
protocol AirSurroundings: AnyObject {
    /// nil without Wi-Fi, or while macOS hides the name.
    var wifi: String? { get }
    var permission: AirPermission { get }
    var onNetworkChange: (() -> Void)? { get set }
    var onPermissionChange: (() -> Void)? { get set }
    /// One reading, nil when it fails.
    func locate(_ answer: @escaping @MainActor ((latitude: Double, longitude: Double)?) -> Void)
    func stopLocating()
    func askPermission()
    func openLocationSettings()
}

/// Knows the air from the Wi-Fi name and the weather. Asks for the location and the weather only while needed; whatever it
/// does not know is taken as the careful air.
@MainActor
final class AirWatch: AirKeeping {
    typealias Cancel = () -> Void
    typealias After = (TimeInterval, @escaping @MainActor () -> Void) -> Cancel
    /// Calls back with the body of a good answer, or nil.
    typealias Send = (URLRequest, @escaping @MainActor (Data?) -> Void) -> Cancel

    static let weatherKey = "cooler.air.weather"
    static let placesKey = "cooler.air.places"
    private static let mostPlaces = 50
    private static let hour: TimeInterval = 3_600
    private static let oldest: TimeInterval = 3 * hour
    private static let retries: [TimeInterval] = [60, 300, 900]

    private struct Stored: Codable {
        var wifi: String
        var air: CoolerPlace.Air
        var isChosen: Bool
        var used: Date
        var place: CoolerPlace { CoolerPlace(wifi: wifi, air: air, isChosen: isChosen) }
    }

    private struct Sky: Codable {
        var spot: Spot
        var dewPointC: Double
        /// Of the weather, as the service says.
        var date: Date
        var fetchedAt: Date
    }

    private struct Seen: Equatable {
        var air: CoolerAir
        var outside: Double?
        var current: CoolerPlace?
        var places: [CoolerPlace]
        var permission: Bool
    }

    var onChange: (() -> Void)?
    var isNeeded = false {
        didSet {
            guard isNeeded != oldValue else { return }
            if isNeeded { remember() } else { stop() }
            publish()
            if isNeeded { ask() }
        }
    }

    private let defaults: UserDefaults
    private let surroundings: any AirSurroundings
    private let now: () -> Date
    private let after: After
    private let send: Send

    private var stored: [Stored]
    private var sky: Sky?
    private var wifi: String?
    private var permission: AirPermission
    /// The network on which the stored weather is known to be about here. nil until macOS first tells a name.
    private var skyNetwork: String??
    /// The choice for a network without a name.
    private var unnamed: CoolerPlace.Air?
    private var seen: Seen?

    private var isAsking = false
    /// Answers of an earlier round are ignored.
    private var round = 0
    private var failures = 0
    private var cancelRequest: Cancel?
    private var cancelNext: Cancel?
    private var cancelExpiry: Cancel?

    init(defaults: UserDefaults, surroundings: any AirSurroundings, now: @escaping () -> Date, after: @escaping After, send: @escaping Send) {
        self.defaults = defaults
        self.surroundings = surroundings
        self.now = now
        self.after = after
        self.send = send
        stored = Self.load([Stored].self, Self.placesKey, from: defaults) ?? []
        sky = Self.load(Sky.self, Self.weatherKey, from: defaults).flatMap { AirMath.lowestPlate(dewPointC: $0.dewPointC) == nil ? nil : $0 }
        wifi = surroundings.wifi
        permission = surroundings.permission
        if permission == .allowed { skyNetwork = .some(wifi) }
        remember()
        seen = current
        surroundings.onNetworkChange = { [weak self] in self?.networkChanged() }
        surroundings.onPermissionChange = { [weak self] in self?.permissionChanged() }
    }

    // MARK: - What is known

    private var freshSky: Sky? {
        guard permission == .allowed, let sky, skyNetwork == nil || skyNetwork == .some(wifi) else { return nil }
        // A time well ahead of the clock means one of the two is wrong.
        return (-900...Self.oldest).contains(now().timeIntervalSince(sky.date)) ? sky : nil
    }

    var outsideDewPointC: Double? { freshSky?.dewPointC }

    var air: CoolerAir {
        let choice = wifi.map { name in stored.first { $0.wifi == name }?.air } ?? unnamed
        if choice == .airConditioned { return AirMath.airConditioned }
        guard let dew = outsideDewPointC, let lowest = AirMath.lowestPlate(dewPointC: dew) else { return .careful }
        return CoolerAir(source: .weather, dewPointC: dew, lowestPlateC: lowest)
    }

    /// Told also for a network that is not stored.
    var currentPlace: CoolerPlace? { wifi.map { name in stored.first { $0.wifi == name }?.place ?? CoolerPlace(wifi: name, air: .weather) } }
    var places: [CoolerPlace] { stored.map(\.place) }
    var hasLocationPermission: Bool { permission == .allowed }

    private var current: Seen {
        Seen(air: air, outside: outsideDewPointC, current: currentPlace, places: places, permission: hasLocationPermission)
    }

    private func publish() {
        cancelExpiry?()
        cancelExpiry = nil
        if isNeeded, let sky = freshSky {
            cancelExpiry = after(sky.date.addingTimeInterval(Self.oldest + 1).timeIntervalSince(now())) { [weak self] in self?.publish() }
        }
        let new = current
        guard new != seen else { return }
        seen = new
        onChange?()
    }

    // MARK: - Choices

    func setAir(_ air: CoolerPlace.Air?, wifi name: String?) {
        guard let name = name ?? wifi else {
            unnamed = air
            return publish()
        }
        if let index = stored.firstIndex(where: { $0.wifi == name }) {
            // Without a choice and without the cooler at work there is no reason to keep the name.
            if air == nil, !isNeeded {
                stored.remove(at: index)
                save(stored, Self.placesKey)
                return publish()
            }
            stored[index].air = air ?? .weather
            stored[index].isChosen = air != nil
            stored[index].used = now()
        } else if let air {
            stored.append(Stored(wifi: name, air: air, isChosen: true, used: now()))
        }
        trim()
        publish()
    }

    func requestLocationPermission() {
        switch surroundings.permission {
        case .notAsked: surroundings.askPermission()
        case .denied: surroundings.openLocationSettings()
        case .allowed: break
        }
    }

    /// Notes that the current network is in use. A new one becomes a place, following the weather, only while the cooler is
    /// at work: a Mac without a cooler collects no names.
    private func remember() {
        guard let wifi else { return }
        if let index = stored.firstIndex(where: { $0.wifi == wifi }) {
            stored[index].used = now()
        } else if isNeeded {
            stored.append(Stored(wifi: wifi, air: .weather, isChosen: false, used: now()))
        } else {
            return
        }
        trim()
    }

    private func trim() {
        while stored.count > Self.mostPlaces {
            guard let index = stored.indices.filter({ stored[$0].wifi != wifi }).min(by: { stored[$0].used < stored[$1].used }) else { break }
            stored.remove(at: index)
        }
        save(stored, Self.placesKey)
    }

    // MARK: - Changes on the Mac

    private func networkChanged() {
        let old = wifi
        readNetwork()
        guard wifi != old else { return publish() }
        restart()
    }

    private func permissionChanged() {
        let new = surroundings.permission
        guard new != permission else { return }
        permission = new
        readNetwork()
        restart()
    }

    private func readNetwork() {
        let name = surroundings.wifi
        // Two networks without a name look the same, so every event may be a new one.
        if name == nil || name != wifi { unnamed = nil }
        guard name != wifi else { return }
        // A network left behind with a name is the one the stored weather was about. Without one, macOS may only be late to tell.
        if skyNetwork == nil, wifi != nil { skyNetwork = .some(wifi) }
        wifi = name
        remember()
    }

    /// Drops the round under way, tells the screens at once and starts over.
    private func restart() {
        stop()
        publish()
        if isNeeded { ask() }
    }

    // MARK: - The weather

    private func stop() {
        round += 1
        isAsking = false
        failures = 0
        cancelRequest?()
        cancelRequest = nil
        surroundings.stopLocating()
        cancelNext?()
        cancelNext = nil
        cancelExpiry?()
        cancelExpiry = nil
    }

    /// Where the Mac is, then the weather there unless the one of the last hour still counts.
    private func ask() {
        guard isNeeded, permission == .allowed, !isAsking else { return }
        cancelNext?()
        cancelNext = nil
        isAsking = true
        let round = round
        surroundings.locate { [weak self] location in
            guard let self, round == self.round else { return }
            located(location.flatMap { Spot(latitude: $0.latitude, longitude: $0.longitude) })
        }
    }

    private func located(_ spot: Spot?) {
        guard let spot else { return failed() }
        if let sky, sky.spot.isFar(from: spot) {
            self.sky = nil
            defaults.removeObject(forKey: Self.weatherKey)
        } else if sky != nil {
            skyNetwork = .some(wifi)
        }
        if let sky = freshSky, case let since = now().timeIntervalSince(sky.fetchedAt), (0..<Self.hour).contains(since) {
            return succeeded(again: Self.hour - since)
        }
        publish()
        let round = round
        cancelRequest = send(Weather.request(for: spot)) { [weak self] data in
            guard let self, round == self.round else { return }
            answered(data, for: spot)
        }
    }

    private func answered(_ data: Data?, for spot: Spot) {
        cancelRequest = nil
        guard let answer = data.flatMap(Weather.parse) else { return failed() }
        guard AirMath.lowestPlate(dewPointC: answer.dewPointC) != nil else {
            // Air this strange is not to be judged by an older answer either.
            sky = nil
            defaults.removeObject(forKey: Self.weatherKey)
            return failed()
        }
        sky = Sky(spot: spot, dewPointC: answer.dewPointC, date: answer.date, fetchedAt: now())
        skyNetwork = .some(wifi)
        save(sky, Self.weatherKey)
        succeeded(again: Self.hour)
    }

    private func succeeded(again seconds: TimeInterval) {
        failures = 0
        next(in: seconds)
    }

    private func failed() {
        let delay = failures < Self.retries.count ? Self.retries[failures] : Self.hour
        failures += 1
        next(in: delay)
    }

    private func next(in seconds: TimeInterval) {
        isAsking = false
        cancelNext = after(seconds) { [weak self] in self?.ask() }
        publish()
    }

    // MARK: - Storage

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, from defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save(_ value: some Encodable, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
