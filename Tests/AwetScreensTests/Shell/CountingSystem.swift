import AwetCore
import Observation

/// A Mac that only counts how often it is read.
@MainActor
@Observable
final class CountingSystem: SystemService {
    var vitals: SystemVitals?
    var topProcesses: [ProcessUse] = []
    var loginItems: [LoginItem] = []
    var snapshotCount = 0
    var protection: [ProtectionCheck] = []
    @ObservationIgnored var protectionReads = 0
    @ObservationIgnored var snapshotReads = 0
    @ObservationIgnored var loginReads = 0

    func startVitals() -> AnyObject { CountingSystem.Token() }
    private final class Token {}
    func refreshProcesses() async {}
    func refreshLoginItems() async { loginReads += 1 }
    func setLoginItem(_ id: String, enabled: Bool) async -> LoginItemChange { .done }
    func refreshProtection() async { protectionReads += 1 }
    func refreshSnapshots() async { snapshotReads += 1 }
    func fix(_ kind: ProtectionCheck.Kind) {}
    func deleteSnapshots() async -> Bool { true }
    func openAppleFeature(_ id: String) {}
}
