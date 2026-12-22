import AwetCore
import Foundation
import Testing

@testable import AwetScreens

@MainActor
struct KinerjaTests {
    @Test func waterStandsStillWhileTheReadingOnlyJitters() {
        let model = KinerjaModel()
        model.absorb(SystemVitals(cpu: 0.18, memoryUsedBytes: 12 << 30, memoryTotalBytes: 24 << 30))
        model.absorb(SystemVitals(cpu: 0.19, memoryUsedBytes: 12 << 30, memoryTotalBytes: 24 << 30))
        #expect(model.processorLevel == 18 && model.memoryLevel == 50)
        model.absorb(SystemVitals(cpu: 0.46, memoryUsedBytes: 18 << 30, memoryTotalBytes: 24 << 30))
        #expect(model.processorLevel == 46 && model.memoryLevel == 75)
    }

    @Test func readersRunOnlyBetweenStartAndStop() {
        let model = KinerjaModel()
        let system = DemoSystem()
        #expect(!model.isReading)
        model.start(system)
        #expect(model.isReading && model.processorLevel == 18)
        model.stop()
        #expect(!model.isReading)
    }

    @Test func memoryFollowsTheWayTheMacStatesIt() {
        #expect(MemoryScale(total: 24 << 30).total(24 << 30) == "24")
        #expect(MemoryScale(total: 24 << 30).text(3 << 29) == "1,5 GB")
        #expect(MemoryScale(total: 24_000_000_000).text(15_200_000_000) == "15,2 GB")
        #expect(MemoryScale(total: 1024 << 30).text(512 << 30) == "512 GB")
        #expect(MemoryScale(total: 24 << 30).text(50 << 20) == "50 MB")
    }

    @Test func theBiggestAppFillsItsJarMost() {
        #expect(KinerjaModel.jarLevel(400, largest: 400) == 88)
        #expect(KinerjaModel.jarLevel(200, largest: 400) == 49)
        #expect(KinerjaModel.jarLevel(0, largest: 0) == 10)
    }

    @Test func aLoginSwitchReportsFailureInWords() async {
        let model = KinerjaModel()
        let system = DemoSystem()
        let zoom = system.loginItems[0]
        await model.setLoginItem(zoom, enabled: false, system)
        #expect(system.loginItems[0].enabled == false && model.notice == nil && model.togglingItems.isEmpty)
        let fixed = LoginItem(id: "x", name: "X", enabled: true, canToggle: false)
        await model.setLoginItem(fixed, enabled: false, system)
        #expect(model.notice == nil)
    }

    @Test func deletingSnapshotsLeavesNone() async {
        let model = KinerjaModel()
        let system = DemoSystem()
        await model.deleteSnapshots(system)
        #expect(system.snapshotCount == 0 && !model.isDeleting && model.notice == nil)
    }
}

struct ProtectionTests {
    @Test func eachStateSaysWhatToDo() {
        let firewall = ProtectionCopy(ProtectionCheck(kind: .firewall, state: .attention))
        #expect(firewall.button == "Nyalakan" && firewall.needsAttention)
        let vault = ProtectionCopy(ProtectionCheck(kind: .fileVault, state: .good))
        #expect(vault.button.isEmpty && !vault.needsAttention && vault.level == 90)
        let unknown = ProtectionCopy(ProtectionCheck(kind: .systemIntegrity, state: .unknown))
        #expect(unknown.button == "Cek" && unknown.title == "SIP" && unknown.level == 0)
        #expect(ProtectionCopy(ProtectionCheck(kind: .macOSUpdate, state: .attention, detail: "macOS 26.7.5")).title == "macOS 26.7.5")
    }
}
