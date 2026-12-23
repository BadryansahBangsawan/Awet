import AwetCore
import Foundation

/// Keeps what Ringkas shows from getting old. It only reads while somebody looks: no timer.
@MainActor
final class SummaryFreshness {
    static let protectionLasts: TimeInterval = 3600, versionsLast: TimeInterval = 86_400
    private var protectionReadAt: Date?

    /// `returned`: the user just came back to Awet, maybe from switching something in System Settings.
    func refresh(_ services: AppServices, returned: Bool, now: Date = Date()) async {
        services.cleanup.refreshDiskAccess()
        services.cleanup.refreshDisk()
        async let versions: Void = AppsModel.of(services.apps).updates.check(olderThan: Self.versionsLast)
        if returned || protectionReadAt.map({ now.timeIntervalSince($0) >= Self.protectionLasts }) ?? true {
            protectionReadAt = now
            await services.system.refreshProtection()
        }
        await versions
    }

    /// The page is made anew on every visit, so what it read and when lives here.
    private static var all: [ObjectIdentifier: (system: any SystemService, model: SummaryFreshness)] = [:]
    static func of(_ system: any SystemService) -> SummaryFreshness {
        if let kept = all[ObjectIdentifier(system)] { return kept.model }
        let model = SummaryFreshness()
        all[ObjectIdentifier(system)] = (system, model)
        return model
    }
}
