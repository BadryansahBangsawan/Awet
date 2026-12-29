import AwetCooler
import AwetCore
import Foundation
import Testing
@testable import AwetApp

@MainActor
struct CoolerCompositionTests {
    @Test func theGuardLiesBesideTheApp() {
        let app = URL(fileURLWithPath: "/Applications/Awet.app/Contents/MacOS/Awet")
        #expect(Composition.coolerGuard(beside: app).path == "/Applications/Awet.app/Contents/MacOS/awet-cooler")
    }

    @Test func theDemoHasNoRealCooler() {
        let services = Composition.services(demo: true)
        Composition.start(services)
        #expect(services.cooler is DemoCooler)
        Composition.stop(services)
    }
}
