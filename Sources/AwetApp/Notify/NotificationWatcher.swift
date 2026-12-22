import AwetCore
import Foundation
import Observation

/// Follows the services and hands what the rules pick to the sender.
@MainActor
final class NotificationWatcher {
    private let services: AppServices
    private let sender: any NoticeSender
    private let defaults: UserDefaults
    private let freeBytes: () -> Int64?
    private let isInFront: () -> Bool
    /// True when the island or the mascot is saying this now.
    private let companionSays: (NoticeKind) -> Bool
    private var rules: NotificationRules
    private var wasEnabled: Bool
    private var clock: Task<Void, Never>?
    private var isSettled = false
    private var free: (bytes: Int64?, readAt: Date)?
    private static let key = "notices.memory"
    /// Nothing is said, and so nothing is asked for, this soon after launch.
    private static let settle = Duration.seconds(30)
    private static let diskAge: TimeInterval = 300

    init(
        services: AppServices, sender: any NoticeSender, defaults: UserDefaults = .standard,
        freeBytes: @escaping () -> Int64?, isInFront: @escaping () -> Bool,
        companionSays: @escaping (NoticeKind) -> Bool = { _ in false }
    ) {
        self.services = services
        self.sender = sender
        self.defaults = defaults
        self.freeBytes = freeBytes
        self.isInFront = isInFront
        self.companionSays = companionSays
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(NotificationMemory.self, from: $0) }
        rules = NotificationRules(memory: saved ?? NotificationMemory())
        wasEnabled = services.preferences.notifications
    }

    func start() {
        guard clock == nil else { return }
        observe()
        // The disk and a state that stays both need a look even when nothing changes.
        clock = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            self?.isSettled = true
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stop() {
        clock?.cancel()
        clock = nil
        isSettled = false
    }

    func check(now: Date = Date()) {
        let battery = services.battery.status
        if free.map({ now.timeIntervalSince($0.readAt) >= Self.diskAge }) ?? true { free = (freeBytes(), now) }
        let facts = NotificationFacts(
            now: now, phase: battery?.phase, mode: battery?.mode ?? .normal, percent: battery?.reading.percent ?? 0,
            updateVersion: services.updater.availableVersion, freeBytes: free?.bytes, isInFront: isInFront(),
            offers: services.setups.offers.filter { $0.expires > now }, isCompanionOff: services.preferences.placement == .off,
            report: services.setups.lastReport)
        let before = rules.memory
        let notices = rules.evaluate(facts)
        if rules.memory != before, let data = try? JSONEncoder().encode(rules.memory) {
            defaults.set(data, forKey: Self.key)
        }
        // With notifications off the memory still moves on, so turning them on does not replay old news.
        if services.preferences.notifications { notices.filter { !companionSays($0.kind) }.forEach(sender.send) }
    }

    private func observe() {
        withObservationTracking {
            _ = (services.battery.status, services.updater.availableVersion, services.preferences.notifications)
            _ = (services.setups.offers, services.setups.lastReport)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.clock != nil else { return }
                self.observe()
                self.settingChanged()
                if self.isSettled { self.check() }
            }
        }
    }

    func settingChanged() {
        let enabled = services.preferences.notifications
        if enabled, !wasEnabled { sender.requestPermission() }
        wasEnabled = enabled
    }
}
