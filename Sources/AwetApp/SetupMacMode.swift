import AwetCore
import Foundation

/// Connects a setup's Mac mode to the battery service, keep awake and the island pages.
@MainActor
final class SetupMacMode: MacModeControl {
    private let battery: any BatteryService
    private let preferences: Preferences
    /// Ends by itself with the process.
    private var awake: (any NSObjectProtocol)?

    init(battery: any BatteryService, preferences: Preferences) {
        self.battery = battery
        self.preferences = preferences
    }

    func read() async -> MacModeValues {
        var values = MacModeValues(keepAwake: awake != nil, islandPages: preferences.islandPages)
        if let rule = activeRule {
            (values.chargeLimit, values.chargeResume, values.chargeRuleID) = (rule.limit, rule.resume, rule.id)
        } else {
            (values.chargeLimit, values.chargeResume) = (battery.settings.limit, battery.settings.resume)
        }
        return values
    }

    func apply(_ mode: MacMode) async -> Set<MacMode.Part> {
        var failed: Set<MacMode.Part> = []
        if let limit = mode.chargeLimit {
            await battery.changeLimit(to: limit)
            let now = activeRule?.limit ?? battery.settings.limit
            if !canLimit || now != limit { failed.insert(.chargeLimit) }
        }
        if let keep = mode.keepAwake { setAwake(keep) }
        if let pages = mode.islandPages { preferences.islandPages = pages }
        return failed
    }

    func restore(_ values: MacModeValues, parts: Set<MacMode.Part>) async -> Set<MacMode.Part> {
        var failed: Set<MacMode.Part> = []
        if parts.contains(.chargeLimit), let limit = values.chargeLimit {
            let resume = values.chargeResume ?? limit - 10
            if let id = values.chargeRuleID {
                if var rule = battery.rules.first(where: { $0.id == id }) {
                    (rule.limit, rule.resume) = (limit, resume)
                    await battery.save(rule: rule)
                    if battery.rules.first(where: { $0.id == id })?.limit != limit { failed.insert(.chargeLimit) }
                }
            } else {
                var settings = battery.settings
                (settings.limit, settings.resume) = (limit, resume)
                await battery.apply(settings)
                if battery.settings.limit != limit { failed.insert(.chargeLimit) }
            }
        }
        if parts.contains(.keepAwake) { setAwake(values.keepAwake == true) }
        if parts.contains(.islandPages), let pages = values.islandPages { preferences.islandPages = pages }
        return failed
    }

    private var activeRule: ChargeRule? { battery.status.flatMap { battery.rules.active(at: $0.reading.date) } }

    /// A limit that nothing enforces is not set.
    private var canLimit: Bool {
        guard battery.settings.enabled, let phase = battery.status?.phase else { return false }
        switch phase {
        case .helperMissing, .unsupported, .conflict: return false
        default: return true
        }
    }

    private func setAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "Awet setup: keep the Mac awake")
        } else if !on, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
    }
}
