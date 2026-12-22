import AwetCore
import AwetScreens
import Foundation
import Observation

/// Registers the setups' global shortcuts and keeps them up to date.
@MainActor
final class SetupShortcuts {
    private let setups: any SetupService
    private let keys: SetupHotKeys
    /// Asked when the window has to come up: a question before the switch, or something that did not open.
    private let showWindow: (String) -> Void

    init(setups: any SetupService, keys: SetupHotKeys, showWindow: @escaping (String) -> Void) {
        (self.setups, self.keys, self.showWindow) = (setups, keys, showWindow)
        keys.onPress = { [weak self] id in
            Task { await self?.open(id) }
        }
        follow()
    }

    func open(_ id: UUID) async {
        guard let plan = await setups.plan(for: id) else { return }
        if plan.needsConfirmation { return showWindow("setup:open.\(id.uuidString)") }
        if await setups.open(plan)?.isClean == false { showWindow("setup:report") }
    }

    private func follow() {
        let now = withObservationTracking {
            setups.setups
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        keys.sync(now)
    }
}
