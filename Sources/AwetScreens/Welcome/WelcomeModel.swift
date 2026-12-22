import AwetCore
import Foundation
import Observation

enum WelcomeStep: String, CaseIterable, Sendable {
    case hello, permissions, limit
}

/// One permission as the first run shows it.
enum WelcomePermission: Equatable {
    case missing
    /// System Settings is open; Awet looks again when it comes back to the front.
    case waiting
    case busy
    case given
    case failed(String)
}

/// The first run: which steps this Mac needs, where the user is, and both permissions.
@MainActor
@Observable
final class WelcomeModel {
    private static let finishedKey = "onboarding.finishedSteps"

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let defaults: UserDefaults
    private var finished: Set<String>
    private var chosen: WelcomeStep
    private var diskProgress: WelcomePermission = .missing
    private var batteryProgress: WelcomePermission = .missing
    /// Why the limit could not be saved.
    private(set) var limitError: String?

    init(services: AppServices, defaults: UserDefaults = .standard) {
        self.services = services
        self.defaults = defaults
        let done = Set(defaults.stringArray(forKey: Self.finishedKey) ?? [])
        finished = done
        chosen = WelcomeStep.allCases.first { !done.contains($0.rawValue) } ?? .limit
    }

    // MARK: Steps

    /// Without a battery that can be controlled there is no limit to choose.
    var controlsBattery: Bool {
        guard let status = services.battery.status else { return false }
        return status.phase != .unsupported
    }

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

    // MARK: Disk access

    var disk: WelcomePermission {
        services.system.protection.first { $0.kind == .diskAccess }?.state == .good ? .given : diskProgress
    }

    func openDiskSettings() {
        diskProgress = .waiting
        services.system.fix(.diskAccess)
    }

    /// Reads the permission again. Says it is still off only after the user went to switch it on.
    func recheckDisk() async {
        guard diskProgress != .busy else { return }
        let asked = diskProgress != .missing
        if asked { diskProgress = .busy }
        await services.system.refreshProtection()
        services.cleanup.refreshDiskAccess()
        diskProgress = asked ? .failed(t("Belum nyala. Cari Awet di daftarnya, terus nyalain.")) : .missing
    }

    // MARK: Battery permission

    var battery: WelcomePermission {
        if batteryProgress == .busy { return .busy }
        switch services.battery.status?.phase {
        case nil, .helperMissing, .unsupported: return batteryProgress
        case .conflict(let apps):
            if case .failed = batteryProgress { return batteryProgress }
            return .failed(t("%@ juga ngatur ngecas. Tutup dulu, terus coba lagi.", apps.first ?? t("App lain")))
        default: return .given
        }
    }

    func allowBattery() async {
        guard battery != .busy, battery != .given else { return }
        batteryProgress = .busy
        await services.battery.installHelper()
        batteryProgress = .failed(services.battery.lastError ?? t("Izinnya belum jadi dikasih. Bisa dicoba lagi kapan aja."))
    }

    // MARK: Limit

    var limit: Int { services.battery.settings.limit }
    var resume: Int { services.battery.settings.resume }

    func set(limit: Int? = nil, resume: Int? = nil) async {
        var settings = services.battery.settings
        settings.limit = limit ?? settings.limit
        settings.resume = min(resume ?? settings.resume, settings.limit - 2)
        await services.battery.apply(settings)
        limitError = services.battery.lastError
    }

    /// Saves the limit on screen, also when nobody touched it. A second try after a failure goes on without saving,
    /// so a full disk cannot lock anyone out of the app.
    func confirmLimit() async -> Bool {
        guard limitError == nil else { return true }
        await set()
        return limitError == nil
    }
}
