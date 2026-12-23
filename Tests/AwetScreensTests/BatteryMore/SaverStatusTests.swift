import AwetCore
import Testing
@testable import AwetScreens

@MainActor
struct SaverStatusTests {
    @Test(arguments: [
        (ChargePhase.drainingToLimit(80), false), (.batteryOnly, false), (.unplugged, false), (.charging(to: 80), true), (.holding(at: 80), true),
        (.adapterOnly, true),
    ])
    func appsAreSlowedWheneverTheMacRunsOnItsBattery(phase: ChargePhase, onCharger: Bool) throws {
        let status = try #require(DemoBattery(phase: phase).status)
        #expect(status.runsOnCharger == onCharger)
        let app = SaverApp(bundleID: "a", name: "A", isOn: true, isRunning: true)
        #expect(app.status(isCharging: status.runsOnCharger) == (onCharger ? "Lagi dicas, jadi jalan normal" : "Pelan, kecuali pas di depan"))
    }
}
