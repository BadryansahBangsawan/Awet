import AwetCore
import Testing
@testable import AwetScreens

@MainActor
struct CoolerModelTests {
    @Test func theCoolerAndTheVitalsAreWatchedOnlyBetweenStartAndStop() {
        let cooler = CountingCooler()
        let system = CountingMac()
        let model = CoolerPageModel()
        model.start(cooler, system)
        model.start(cooler, system)
        #expect(cooler.watchers == 1 && system.watchers == 1 && model.isReading)
        model.stop()
        #expect(cooler.watchers == 0 && system.watchers == 0 && !model.isReading)
    }
}
