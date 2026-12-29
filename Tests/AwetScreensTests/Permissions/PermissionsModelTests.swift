import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct PermissionsModelTests {
    private let battery = WelcomeDemoBattery()
    private let permissions = DemoPermissions(.notAsked)

    private func services() -> AppServices {
        var services = Demo.services(permissions: permissions)
        services.battery = battery
        return services
    }

    private func until(_ done: () -> Bool) async {
        // In real time: a count of yields says nothing on a busy Mac.
        let limit = ContinuousClock.now + .seconds(30)
        while !done(), ContinuousClock.now < limit { await Task.yield() }
    }

    @Test func oneButtonAsksForEverythingWithDiskLast() async {
        let model = PermissionsModel(services: services())
        #expect(model.items.count == 9 && !model.isComplete)
        await model.askAll()
        #expect(permissions.asked == [.notifications, .calendar, .camera, .location, .automation, .accessibility, .screen, .disk])
        #expect(battery.installs == 1 && model.isComplete)
    }

    @Test func aNoGoesOnAndNothingIsAskedTwice() async {
        permissions.states[.calendar] = .granted
        permissions.answers = [.camera: .denied, .automation: .denied]
        battery.answer = .refuse("Password-nya salah")
        let model = PermissionsModel(services: services())
        await model.askAll()
        #expect(permissions.asked == [.notifications, .camera, .location, .automation, .accessibility, .screen, .disk])
        #expect(battery.installs == 1 && model.batteryProblem == "Password-nya salah")
        #expect(model.state(.battery) == .denied && model.state(.mac(.camera)) == .denied && !model.isComplete)
    }

    @Test func aSkipGoesOnToTheNext() async {
        permissions.unanswered = [.accessibility]
        let model = PermissionsModel(services: services())
        let round = Task { await model.askAll() }
        await until { model.asking == .mac(.accessibility) }
        #expect(permissions.asked.last == .accessibility)
        model.skip()
        await round.value
        #expect(permissions.asked.suffix(2) == [.screen, .disk])
    }

    @Test func leavingThePageAsksNothingMore() async {
        permissions.unanswered = [.camera]
        let model = PermissionsModel(services: services())
        let round = Task { await model.askAll() }
        await until { model.asking == .mac(.camera) }
        model.stop()
        await round.value
        #expect(permissions.asked == [.notifications, .calendar, .camera] && battery.installs == 0)
    }

    @Test func aClickedTileAsksOnlyThatOne() async {
        let model = PermissionsModel(services: services())
        await model.ask(.mac(.location))
        await model.ask(.mac(.location))
        #expect(permissions.asked == [.location])
    }

    @Test func thePasswordIsAskedOnlyOnce() async {
        battery.answer = .never
        let model = PermissionsModel(services: services())
        let first = Task { await model.ask(.battery) }
        await until { battery.installs == 1 }
        #expect(model.asking == .battery)
        await model.ask(.battery)
        #expect(battery.installs == 1)
        first.cancel()
    }

    @Test func aHelperThatIsThereOrNoBatteryIsLeftAlone() async {
        battery.status?.phase = .charging(to: 80)
        await PermissionsModel(services: services()).askAll()
        battery.status?.phase = .unsupported
        let model = PermissionsModel(services: services())
        #expect(model.items.count == 8 && model.isComplete)
        #expect(battery.installs == 0)
    }

    @Test func anotherLimiterIsNamed() {
        battery.status?.phase = .conflict(["AlDente"])
        #expect(PermissionsModel(services: services()).batteryProblem?.contains("AlDente") == true)
    }

    @Test func aGivenDiskReachesTheOtherPages() async {
        let cleanup = DemoCleanup()
        cleanup.hasDiskAccess = false
        var services = Demo.services(cleanup: cleanup, permissions: permissions)
        services.battery = battery
        #expect(!services.diskNeedsReopen)
        await services.askDisk()
        #expect(permissions.asked == [.disk] && permissions.reopened == 0)
        // Given, but this copy of Awet still cannot read.
        permissions.needsReopen = true
        #expect(services.diskNeedsReopen)
        await services.askDisk()
        #expect(permissions.asked == [.disk] && permissions.reopened == 1)
    }
}
