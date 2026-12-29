import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// The Mac, the weather service and the clock, all by hand.
@MainActor
final class FakeWorld: AirSurroundings {
    var wifi: String? = "Rumah"
    var permission = AirPermission.allowed
    var onNetworkChange: (() -> Void)?
    var onPermissionChange: (() -> Void)?

    var now = Date(timeIntervalSince1970: 1_798_545_600)
    var spot: (latitude: Double, longitude: Double)? = (-6.2, 106.8)
    /// What the service answers: a dew point, or nil for no internet.
    var dew: Double? = 25
    /// Answers wait in `held` instead of coming back at once.
    var holds = false
    var held: [() -> Void] = []
    var locations = 0, asked = 0, opened = 0, cancelledRequests = 0, cancelledLocations = 0
    var requests: [(date: Date, url: String)] = []
    private var timers: [(id: Int, due: Date, action: @MainActor () -> Void)] = []
    private var nextID = 0

    let defaults: UserDefaults
    init() {
        let suite = "awet.tests.air.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    func make() -> AirWatch {
        AirWatch(
            defaults: defaults, surroundings: self, now: { [unowned self] in now },
            after: { [unowned self] seconds, action in
                nextID += 1
                let id = nextID
                timers.append((id, now.addingTimeInterval(seconds), action))
                return { [weak self] in self?.timers.removeAll { $0.id == id } }
            },
            send: { [unowned self] request, done in
                requests.append((now, request.url!.absoluteString))
                let stamp = ISO8601DateFormatter().string(from: now).prefix(16)
                let data = dew.map { Data(#"{"current":{"time":"\#(stamp)","dew_point_2m":\#($0)}}"#.utf8) }
                if holds { held.append { done(data) } } else { done(data) }
                return { [weak self] in self?.cancelledRequests += 1 }
            })
    }

    var waiting: Int { timers.count }

    func advance(_ seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while let next = timers.filter({ $0.due <= end }).min(by: { $0.due < $1.due }) {
            timers.removeAll { $0.id == next.id }
            now = next.due
            next.action()
        }
        now = end
    }

    func join(_ name: String?) {
        wifi = name
        onNetworkChange?()
    }

    func locate(_ answer: @escaping @MainActor ((latitude: Double, longitude: Double)?) -> Void) {
        locations += 1
        let spot = spot
        if holds { held.append { answer(spot) } } else { answer(spot) }
    }

    func stopLocating() { cancelledLocations += 1 }
    func askPermission() { asked += 1 }
    func openLocationSettings() { opened += 1 }
}

@MainActor
struct AirWatchTests {
    @Test func unknownUntilWeatherIsNeeded() {
        let world = FakeWorld()
        let watch = world.make()
        #expect(watch.air == .careful)
        #expect(watch.outsideDewPointC == nil)
        world.advance(86_400)
        #expect(world.requests.isEmpty)
        #expect(world.locations == 0)
        #expect(world.waiting == 0)
    }

    @Test func neededAsksOnceAndKnowsTheAir() {
        let world = FakeWorld()
        let watch = world.make()
        var changes = 0
        watch.onChange = { changes += 1 }
        watch.isNeeded = true
        #expect(watch.air == CoolerAir(source: .weather, dewPointC: 25, lowestPlateC: 27))
        #expect(watch.outsideDewPointC == 25)
        #expect(world.requests.count == 1)
        // One for the network joining the places, one for the weather.
        #expect(changes == 2)
    }

    @Test func asksAgainAfterAnHourAndTellsOnlyRealChanges() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        var changes = 0
        watch.onChange = { changes += 1 }
        world.advance(3_599)
        #expect(world.requests.count == 1)
        world.advance(1)
        #expect(world.requests.count == 2)
        #expect(changes == 0)
        world.dew = 20
        world.advance(3_600)
        #expect(changes == 1)
        #expect(watch.air.lowestPlateC == 22)
    }

    @Test func failureTriesAgainAfterOneFiveFifteenThenHourly() {
        let world = FakeWorld()
        world.dew = nil
        let watch = world.make()
        let start = world.now
        watch.isNeeded = true
        world.advance(60 + 300 + 900 + 3_600 + 3_600)
        #expect(world.requests.map { $0.date.timeIntervalSince(start) } == [0, 60, 360, 1_260, 4_860, 8_460])
        #expect(watch.air == .careful)
    }

    @Test func noLocationReadingIsAFailureToo() {
        let world = FakeWorld()
        world.spot = nil
        let watch = world.make()
        watch.isNeeded = true
        #expect(watch.air == .careful)
        world.spot = (-6.2, 106.8)
        world.advance(60)
        #expect(watch.air.lowestPlateC == 27)
    }

    @Test func oneRequestAtATime() {
        let world = FakeWorld()
        world.holds = true
        let watch = world.make()
        watch.isNeeded = true
        watch.isNeeded = true
        world.onPermissionChange?()
        world.advance(86_400)
        #expect(world.locations == 1)
        world.held.removeFirst()()
        world.advance(86_400)
        #expect(world.requests.count == 1)
        #expect(world.held.count == 1)
    }

    @Test func notNeededCancelsEverything() {
        let world = FakeWorld()
        world.holds = true
        let watch = world.make()
        watch.isNeeded = true
        world.held.removeFirst()()
        watch.isNeeded = false
        #expect(world.cancelledRequests == 1)
        #expect(world.cancelledLocations == 1)
        #expect(world.waiting == 0)
        world.held.removeFirst()()
        #expect(watch.outsideDewPointC == nil)
        #expect(world.waiting == 0)
        world.advance(86_400)
        #expect(world.requests.count == 1)
    }

    @Test func neededAgainWithinTheHourDoesNotAskAgain() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        watch.isNeeded = false
        world.advance(600)
        watch.isNeeded = true
        #expect(world.requests.count == 1)
        world.advance(3_000)
        #expect(world.requests.count == 2)
    }

    @Test func weatherOlderThanThreeHoursIsUnknown() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        world.dew = nil
        var changes = 0
        watch.onChange = { changes += 1 }
        world.advance(3 * 3_600)
        #expect(watch.air.lowestPlateC == 27)
        #expect(changes == 0)
        world.advance(2)
        #expect(watch.air == .careful)
        #expect(watch.outsideDewPointC == nil)
        #expect(changes == 1)
    }

    @Test func impossibleDewPointThrowsTheWeatherAway() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        world.dew = 60
        world.advance(3_600)
        #expect(watch.air == .careful)
        #expect(watch.outsideDewPointC == nil)
    }

    @Test func restartWithoutInternetStillKnowsTheWeather() {
        let world = FakeWorld()
        world.make().isNeeded = true
        world.advance(0)
        world.dew = nil
        world.spot = nil
        let restarted = world.make()
        #expect(restarted.air.lowestPlateC == 27)
    }

    @Test func permissionToldLateAfterARestartKeepsTheStoredWeather() {
        let world = FakeWorld()
        world.make().isNeeded = true
        world.permission = .notAsked
        world.wifi = nil
        let restarted = world.make()
        #expect(restarted.air == .careful)
        world.permission = .allowed
        world.wifi = "Rumah"
        world.onPermissionChange?()
        #expect(restarted.air.lowestPlateC == 27)
    }

    @Test func storedWeatherHoldsOnlyRoundedCoordinates() throws {
        let world = FakeWorld()
        world.spot = (-6.175392, 106.827153)
        world.make().isNeeded = true
        let stored = String(decoding: try #require(world.defaults.data(forKey: AirWatch.weatherKey)), as: UTF8.self)
        #expect(!stored.contains("175"))
        #expect(!stored.contains("827"))
        #expect(world.requests.first?.url.contains("latitude=-6.2&longitude=106.8&") == true)
    }

    @Test(arguments: [(0.3, 27.0), (0.4, 29.0)])
    func movingFarThrowsTheWeatherAway(degrees: Double, lowest: Double) {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        watch.isNeeded = false
        world.spot = (-6.2 + degrees, 106.8)
        world.dew = nil
        world.advance(60)
        watch.isNeeded = true
        #expect(watch.air.lowestPlateC == lowest)
    }

    @Test func noPermissionIsCarefulAndSilent() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        world.permission = .denied
        world.wifi = nil
        world.onPermissionChange?()
        #expect(watch.air == .careful)
        #expect(watch.outsideDewPointC == nil)
        #expect(!watch.hasLocationPermission)
        #expect(world.waiting == 0)
        world.advance(86_400)
        #expect(world.requests.count == 1)
        #expect(world.asked == 0)
    }

    @Test func permissionGivenWhileNeededStartsTheWeather() {
        let world = FakeWorld()
        world.permission = .notAsked
        world.wifi = nil
        let watch = world.make()
        watch.isNeeded = true
        #expect(world.locations == 0)
        #expect(world.asked == 0)
        world.permission = .allowed
        world.wifi = "Rumah"
        world.onPermissionChange?()
        #expect(watch.hasLocationPermission)
        #expect(watch.air.lowestPlateC == 27)
        #expect(watch.currentPlace == CoolerPlace(wifi: "Rumah", air: .weather))
    }

    @Test func permissionIsAskedOrSettingsOpened() {
        let world = FakeWorld()
        let watch = world.make()
        watch.requestLocationPermission()
        #expect((world.asked, world.opened) == (0, 0))
        world.permission = .notAsked
        watch.requestLocationPermission()
        #expect((world.asked, world.opened) == (1, 0))
        world.permission = .denied
        watch.requestLocationPermission()
        #expect((world.asked, world.opened) == (1, 1))
    }

    @Test func choiceIsStoredPerNetworkAndForgotten() {
        let world = FakeWorld()
        let watch = world.make()
        watch.setAir(.airConditioned, wifi: nil)
        #expect(watch.air == AirMath.airConditioned)
        #expect(watch.currentPlace == CoolerPlace(wifi: "Rumah", air: .airConditioned, isChosen: true))
        watch.setAir(.airConditioned, wifi: "Kampus")
        #expect(world.make().places.map(\.wifi) == ["Rumah", "Kampus"])
        #expect(world.make().air == AirMath.airConditioned)
        watch.setAir(nil, wifi: nil)
        #expect(watch.currentPlace == CoolerPlace(wifi: "Rumah", air: .weather))
        #expect(watch.air == .careful)
        #expect(world.make().places.map(\.wifi) == ["Kampus"])
        watch.isNeeded = true
        watch.setAir(.airConditioned, wifi: nil)
        watch.setAir(nil, wifi: nil)
        #expect(world.make().places.last == CoolerPlace(wifi: "Rumah", air: .weather))
    }

    @Test func aNameIsStoredOnlyWhenChosenOrWhileNeeded() {
        let world = FakeWorld()
        let watch = world.make()
        world.join("Kafe")
        #expect(watch.currentPlace == CoolerPlace(wifi: "Kafe", air: .weather))
        #expect(watch.places.isEmpty)
        #expect(world.defaults.data(forKey: AirWatch.placesKey) == nil)
        #expect((world.locations, world.requests.count) == (0, 0))
        watch.isNeeded = true
        #expect(watch.places == [CoolerPlace(wifi: "Kafe", air: .weather)])
        #expect(world.make().places.map(\.wifi) == ["Kafe"])
    }

    @Test func withoutANameTheChoiceHoldsUntilTheNetworkChanges() {
        let world = FakeWorld()
        world.wifi = nil
        let watch = world.make()
        watch.setAir(.airConditioned, wifi: nil)
        #expect(watch.air == AirMath.airConditioned)
        #expect(watch.currentPlace == nil)
        #expect(watch.places.isEmpty)
        world.join(nil)
        #expect(watch.air == .careful)
    }

    @Test func airConditionedRoomStillShowsTheWeatherOutside() {
        let world = FakeWorld()
        let watch = world.make()
        watch.setAir(.airConditioned, wifi: nil)
        watch.isNeeded = true
        #expect(watch.air == AirMath.airConditioned)
        #expect(watch.outsideDewPointC == 25)
    }

    @Test func leavingTheAirConditionedRoomIsCarefulInTheSameCall() {
        let world = FakeWorld()
        let watch = world.make()
        watch.setAir(.airConditioned, wifi: nil)
        watch.isNeeded = true
        world.holds = true
        var seen: [Double] = []
        watch.onChange = { seen.append(watch.air.lowestPlateC) }
        world.join("Kafe")
        #expect(watch.air == .careful)
        #expect(seen == [29])
        #expect(watch.currentPlace == CoolerPlace(wifi: "Kafe", air: .weather))
        // Found to be nearby: the weather of the last hour counts here too.
        world.held.removeFirst()()
        #expect(watch.air.lowestPlateC == 27)
        #expect(world.requests.count == 1)
    }

    @Test func backOnTheSameNetworkTheWeatherCountsAgain() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        watch.isNeeded = false
        world.join(nil)
        #expect(watch.air == .careful)
        world.join("Rumah")
        #expect(watch.air.lowestPlateC == 27)
    }

    @Test func theSameNetworkAgainIsNoChange() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        var changes = 0
        watch.onChange = { changes += 1 }
        world.join("Rumah")
        #expect(changes == 0)
        #expect(world.locations == 1)
    }

    @Test func atMostFiftyPlacesTheLongestUnusedGoesFirst() {
        let world = FakeWorld()
        let watch = world.make()
        watch.isNeeded = true
        for number in 1...49 {
            world.advance(60)
            world.join("Wifi \(number)")
        }
        world.advance(60)
        world.join("Rumah")
        world.advance(60)
        world.join("Baru")
        #expect(watch.places.count == 50)
        #expect(!watch.places.contains { $0.wifi == "Wifi 1" })
        #expect(watch.places.contains { $0.wifi == "Rumah" })
    }
}
