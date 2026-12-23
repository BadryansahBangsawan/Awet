import AwetCore
import Foundation
import Observation

enum WelcomeStep: String, CaseIterable, Sendable {
    case hello, permissions, limit
}

/// The first run: which steps this Mac needs, and where the user is.
@MainActor
@Observable
final class WelcomeModel {
    private static let finishedKey = "onboarding.finishedSteps"

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let defaults: UserDefaults
    let permissions: PermissionsModel
    private var finished: Set<String>
    private var chosen: WelcomeStep
    /// Why the limit could not be saved.
    private(set) var limitError: String?
    /// The water is on its way between two steps; keys and clicks wait until it is gone.
    var isWashing = false

    init(services: AppServices, defaults: UserDefaults = .standard) {
        self.services = services
        self.defaults = defaults
        permissions = PermissionsModel(services: services)
        let done = Set(defaults.stringArray(forKey: Self.finishedKey) ?? [])
        finished = done
        chosen = WelcomeStep.allCases.first { !done.contains($0.rawValue) } ?? .limit
    }

    // MARK: Steps

    /// Without a battery that can be controlled there is no limit to choose.
    var controlsBattery: Bool { services.controlsBattery }

    var steps: [WelcomeStep] { controlsBattery ? WelcomeStep.allCases : [.hello, .permissions] }
    var step: WelcomeStep { steps.contains(chosen) ? chosen : steps.last ?? .hello }
    var index: Int { steps.firstIndex(of: step) ?? 0 }
    var isLast: Bool { step == steps.last }

    /// Marks this step as finished. False when it was the last one.
    func advance() -> Bool {
        let now = index
        finished.insert(step.rawValue)
        defaults.set(finished.sorted(), forKey: Self.finishedKey)
        guard now + 1 < steps.count else { return false }
        chosen = steps[now + 1]
        return true
    }

    func back() {
        guard index > 0 else { return }
        chosen = steps[index - 1]
    }

    func finish() {
        defaults.removeObject(forKey: Self.finishedKey)
        services.preferences.onboardingDone = true
    }

    // MARK: Limit

    /// The rule that decides right now, for someone who comes back with a schedule. It wins over the general limit.
    private var ruleInForce: ChargeRule? {
        (services.battery.status?.reading.date).flatMap { services.battery.rules.active(at: $0) }
    }
    var limit: Int { ruleInForce?.limit ?? services.battery.settings.limit }
    var resume: Int { ruleInForce?.resume ?? services.battery.settings.resume }

    /// Writes the general limit, and the rule in force too, so the limit that was picked is the one that counts.
    func set(limit: Int? = nil, resume: Int? = nil) async {
        let battery = services.battery
        var settings = battery.settings
        settings.limit = limit ?? self.limit
        settings.resume = min(resume ?? self.resume, settings.limit - 2)
        await battery.apply(settings)
        var error = battery.lastError
        if ruleInForce != nil {
            await battery.changeLimit(to: settings.limit, resume: settings.resume)
            error = error ?? battery.lastError
        }
        limitError = error
    }

    /// Saves the limit on screen, also when nobody touched it. A second try after a failure goes on without saving,
    /// so a full disk cannot lock anyone out of the app.
    func confirmLimit() async -> Bool {
        // A rule in force that was not touched already holds the limit on screen.
        guard limitError == nil, ruleInForce == nil else { return true }
        await set()
        return limitError == nil
    }
}
