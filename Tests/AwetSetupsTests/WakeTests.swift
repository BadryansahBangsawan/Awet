import AwetCore
import Foundation
import Testing
@testable import AwetSetups

/// The moments after waking, when displays and disks are still coming back.
@MainActor
struct WakeTests {
    let bench = Bench()
    var mac: FakeMac { bench.mac }
    var service: LiveSetupService { bench.service }

    private func done() { service.stop(); bench.clean() }
    private func start() async {
        service.start()
        #expect(await eventually { service.watch != nil })
        await settle()
    }

    @Test func `a time reached right around waking waits until the Mac has settled`() async {
        defer { done() }
        bench.save("Ngoding", [bench.app("test.editor")]) {
            $0.triggers = [SetupTrigger(kind: .schedule(days: Set(1...5), minute: 540), start: .atOnce)]
        }
        await start()
        mac.send(.willSleep)
        await settle()
        mac.holdsSettling = true
        mac.now = date("2026-12-22 09:01")
        mac.send(.didWake)
        await settle()
        #expect(!mac.isOpen("test.editor") && service.offers.isEmpty)
        mac.holdsSettling = false
        #expect(await eventually { mac.isOpen("test.editor") })
    }

    @Test func `a disk and a display that are slow to come back are not new`() async {
        defer { done() }
        let desk = FakeMac.screen("meja", CGRect(x: 1440, y: 0, width: 1920, height: 1080)), disk = DiskReference(id: "D1", name: "Arsip")
        bench.save("Meja") { $0.triggers = [SetupTrigger(kind: .display(desk.reference))] }
        bench.save("Arsip") { $0.triggers = [SetupTrigger(kind: .disk(disk))] }
        func plug(_ isIn: Bool) {
            mac.screens = [mac.screens[0]] + (isIn ? [desk] : [])
            mac.drives = isIn ? [disk] : []
            for event in [MacEvent.displays, .disks] { mac.send(event) }
        }
        plug(true)
        await start()
        mac.send(.willSleep)
        await settle()
        plug(false)
        mac.now = mac.now.addingTimeInterval(1800)
        mac.send(.didWake)
        await settle()
        mac.now = mac.now.addingTimeInterval(40)
        plug(true)
        await settle()
        #expect(service.offers.isEmpty)

        plug(false)
        await settle()
        mac.now = mac.now.addingTimeInterval(300)
        plug(true)
        #expect(await eventually { service.offers.count == 2 }, "later it is a connection like any other")
    }
}
