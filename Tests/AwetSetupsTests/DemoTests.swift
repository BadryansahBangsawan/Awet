import AwetCore
import Foundation
import Testing

@MainActor
struct DemoTests {
    @Test func `each demo shows its state`() async throws {
        #expect(DemoSetups().setups.map(\.name) == ["Ngoding", "Kuliah", "Bengkel", "Meeting"])
        #expect(DemoSetups(.empty).setups.isEmpty)
        #expect(DemoSetups(.active).activeID == DemoSetups(.active).setups[0].id)
        #expect(await DemoSetups(.noAccessibility).record(asking: false).layout == nil)
        #expect(DemoSetups(.noLocation).surroundings.wifi == nil)
        #expect(DemoSetups(.opening).run != nil)
        #expect(DemoSetups(.missingItem).lastReport?.problems.count == 2)
        #expect(DemoSetups(.offer).offers.first?.text == "Jam 9. Buka Ngoding?")
        #expect(DemoSetups(.lateOffer).offers.first?.text == "Jam 9 tadi kelewat. Buka Ngoding sekarang?")
        let busy = DemoSetups(.beforeSwitch)
        let plan = try #require(await busy.plan(for: busy.setups[0].id))
        guard case .runningWork(_, let jobs) = plan.questions.first else { Issue.record("no question"); return }
        #expect(jobs.count == 6)
        let imported = DemoSetups(.importedCommands)
        #expect(await imported.plan(for: imported.setups[0].id)?.questions.count == 1)
    }

    @Test func `a demo switch shows progress and can be finished`() async throws {
        let demo = DemoSetups()
        demo.stepDelay = 0
        let plan = try #require(await demo.plan(for: demo.setups[0].id))
        #expect(await demo.open(plan)?.isClean == true)
        #expect(demo.activeID == demo.setups[0].id)
        #expect(await demo.finish())
        #expect(demo.activeID == nil)
    }
}
