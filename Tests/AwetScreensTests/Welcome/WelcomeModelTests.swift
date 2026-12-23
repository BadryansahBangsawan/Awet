import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct WelcomeModelTests {
    @MainActor
    private struct Mac {
        let battery: WelcomeDemoBattery
        let services: AppServices
        let defaults: UserDefaults

        init(phase: ChargePhase = .helperMissing) throws {
            defaults = try #require(UserDefaults.temporary())
            battery = WelcomeDemoBattery(phase: phase)
            var services = Demo.services()
            services.battery = battery
            services.preferences = Preferences(defaults: defaults)
            self.services = services
        }
        func model() -> WelcomeModel { WelcomeModel(services: services, defaults: defaults) }
    }

    @Test func threeStepsThenDone() throws {
        let mac = try Mac()
        let model = mac.model()
        #expect(model.steps == [.hello, .permissions, .limit] && model.step == .hello)
        #expect(model.advance() && model.step == .permissions)
        #expect(model.advance() && model.step == .limit && model.isLast)
        #expect(!model.advance() && !mac.services.preferences.onboardingDone)
        model.finish()
        #expect(mac.services.preferences.onboardingDone)
    }

    @Test func goingBackStopsAtTheFirstStep() throws {
        let model = try Mac().model()
        model.back()
        #expect(model.step == .hello)
        _ = model.advance()
        model.back()
        #expect(model.step == .hello)
    }

    @Test func quittingHalfwayComesBackToTheFirstUnfinishedStepWithTheLimit() async throws {
        let mac = try Mac()
        let first = mac.model()
        _ = first.advance()
        #expect(mac.model().step == .permissions)
        _ = first.advance()
        await first.set(limit: 73)
        let again = mac.model()
        #expect(again.step == .limit && again.limit == 73)
    }

    @Test func withoutChargeControlTheBatteryPartsAreLeftOut() throws {
        let unsupported = try Mac(phase: .unsupported).model()
        #expect(unsupported.steps == [.hello, .permissions] && !unsupported.controlsBattery)
        #expect(!unsupported.permissions.items.contains(.battery))
        let mac = try Mac()
        mac.battery.status = nil
        let model = mac.model()
        #expect(model.advance() && model.isLast && !model.advance())
    }

    @Test func aBatteryThatShowsUpLateAddsItsStep() throws {
        let mac = try Mac()
        let status = mac.battery.status
        mac.battery.status = nil
        let model = mac.model()
        #expect(model.steps.count == 2)
        mac.battery.status = status
        #expect(model.steps.count == 3)
    }

    @Test func theLimitKeepsTheResumePointBelowIt() async throws {
        let mac = try Mac()
        let model = mac.model()
        await model.set(limit: 60)
        #expect(model.limit == 60 && model.resume == 58)
        await model.set(limit: 100, resume: 90)
        #expect(mac.battery.settings.limit == 100 && mac.battery.settings.resume == 90)
    }

    @Test func aLimitThatCannotBeSavedSaysSoOnceAndLetsYouGoOn() async throws {
        let mac = try Mac()
        mac.battery.applyError = "Disk penuh"
        let model = mac.model()
        #expect(await model.confirmLimit() == false)
        #expect(model.limitError == "Disk penuh")
        #expect(await model.confirmLimit())
        mac.battery.applyError = nil
        await model.set(limit: 80)
        #expect(model.limitError == nil)
    }

    @Test func thePickedLimitCountsWhenARuleIsInForce() async throws {
        let mac = try Mac()
        mac.battery.rules = [ChargeRule(place: .home, days: Set(1...7), startMinute: 0, endMinute: 1439, limit: 60, resume: 50)]
        let model = mac.model()
        #expect(model.limit == 60, "the screen shows the limit that counts now")
        #expect(await model.confirmLimit())
        #expect(mac.battery.settings.limit == 80, "leaving the rule as it is keeps the general limit")
        await model.set(limit: 90, resume: 80)
        #expect(model.limit == 90 && mac.battery.rules.map(\.limit) == [90] && mac.battery.rules.map(\.resume) == [80])
        #expect(mac.battery.settings.limit == 90)
    }
}
