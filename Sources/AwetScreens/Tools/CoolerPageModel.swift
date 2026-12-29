import AwetCore
import AwetUI
import Observation

/// Holds the readers of the Pendingin page, and turns its fan.
@MainActor
@Observable
final class CoolerPageModel {
    @ObservationIgnored private var tokens: [AnyObject] = []
    /// Turns the fan of the third object.
    let motion = FanMotion()

    /// Readers run only between `start` and `stop`.
    func start(_ cooler: any CoolerService, _ system: any SystemService) {
        guard tokens.isEmpty else { return }
        tokens = [cooler.watch(), system.startVitals()]
    }

    func stop() { tokens = [] }

    var isReading: Bool { !tokens.isEmpty }
}
