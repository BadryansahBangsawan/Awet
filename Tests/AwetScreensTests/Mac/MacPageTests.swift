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

@MainActor
struct BubbleTests {
    private let spot = BubbleFloat.Spot(center: CGPoint(x: 100, y: 100), radius: 60)

    @Test func aBubbleStepsAwayFromThePointerOnlyWhenNear() {
        #expect(BubbleFloat.dodge(spot, from: CGPoint(x: 300, y: 100)) == .zero)
        let left = BubbleFloat.dodge(spot, from: CGPoint(x: 60, y: 100))
        #expect(left.width > 0 && left.width <= BubbleFloat.push && left.height == 0)
        #expect(BubbleFloat.dodge(spot, from: spot.center).height == -BubbleFloat.push)
    }

    @Test func bobbingEndsEvenWithThePointerLeftThere() {
        let motion = BubbleFloat()
        motion.appear([spot], still: false)
        motion.point(at: CGPoint(x: 60, y: 100), still: false)
        var seconds = 0.0
        while motion.step(1.0 / 60), seconds < 30 { seconds += 1.0 / 60 }
        #expect(!motion.isMoving && seconds < 12)
        #expect(motion.offset(0).width > 0)
        motion.rest()
        #expect(motion.offset(0) == .zero)
    }

    @Test func nothingMovesWithReduceMotion() {
        let motion = BubbleFloat()
        motion.appear([spot], still: true)
        motion.point(at: CGPoint(x: 60, y: 100), still: true)
        motion.pop(0, still: true)
        #expect(motion.offset(0) == .zero && !motion.isMoving)
    }
}
