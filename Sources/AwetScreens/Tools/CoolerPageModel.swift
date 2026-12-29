import AwetCore
import AwetUI
import Observation

/// Holds the readers of the Pendingin page and turns its fan, or remembers which of its pages is open and the rules
/// being changed. The second kind lives as long as the room's page is registered, so a draft survives a visit to
/// another room.
@MainActor
@Observable
final class CoolerPageModel {
    enum Place: Equatable { case home, rules, places }

    @ObservationIgnored private var tokens: [AnyObject] = []
    /// Turns the fan of the third object.
    let motion = FanMotion()

    private(set) var place = Place.home
    /// nil while nothing was changed.
    private(set) var draft: CoolerRules?
    /// The question before a changed draft is thrown away.
    var asksDiscard = false
    /// The Wi-Fi whose card is open.
    var openPlace: String?

    /// Readers run only between `start` and `stop`.
    func start(_ cooler: any CoolerService, _ system: any SystemService) {
        guard tokens.isEmpty else { return }
        tokens = [cooler.watch(), system.startVitals()]
    }

    func stop() { tokens = [] }

    var isReading: Bool { !tokens.isEmpty }

    func open(_ place: Place) { self.place = place }

    func rules(_ cooler: any CoolerService) -> CoolerRules { draft ?? cooler.rules }

    func isChanged(_ cooler: any CoolerService) -> Bool { draft.map { $0 != cooler.rules } ?? false }

    func edit(_ cooler: any CoolerService, _ change: (inout CoolerRules) -> Void) {
        var rules = rules(cooler)
        change(&rules)
        draft = rules
    }

    func restoreDefaults() { draft = CoolerRules() }

    func apply(_ cooler: any CoolerService) {
        guard isChanged(cooler), let draft else { return }
        cooler.setRules(draft)
        self.draft = nil
    }

    /// Back to the page; a changed draft is asked about first.
    func back(_ cooler: any CoolerService) {
        if place == .rules && isChanged(cooler) {
            asksDiscard = true
        } else {
            discard()
        }
    }

    /// Drops the draft and goes back.
    func discard() {
        draft = nil
        asksDiscard = false
        place = .home
    }

    /// The room is left. A changed draft stays where it was, so nothing is lost unasked.
    func leave(_ cooler: any CoolerService) {
        asksDiscard = false
        openPlace = nil
        if !(place == .rules && isChanged(cooler)) { discard() }
    }
}
