import AwetCore
import Foundation
import Testing
@testable import AwetSetups

@MainActor
struct TriggerTests {
    let bench = Bench()
    var mac: FakeMac { bench.mac }
    var service: LiveSetupService { bench.service }
    nonisolated static let weekdays = Set(1...5)

    private func done() { service.stop(); bench.clean() }
    private func start(_ service: LiveSetupService? = nil) async {
        let service = service ?? self.service
        service.start()
        #expect(await eventually { service.watch != nil })
        await settle()
    }
    @discardableResult
    private func scheduled(_ name: String = "Ngoding", minute: Int = 540, days: Set<Int> = weekdays, _ start: SetupTrigger.Start = .offer, _ items: [SetupItem] = [], mayClose: Bool = false) -> WorkSetup {
        bench.save(name, items) {
            $0.triggers = [SetupTrigger(kind: .schedule(days: days, minute: minute), start: start)]
            $0.automaticMayClose = mayClose
        }
    }

    // MARK: Schedule. The fake day is Tuesday 22 December 2026, 08:00 in Jakarta.

    @Test func `a schedule offers its setup at that time, once`() async {
        defer { done() }
        let setup = scheduled()
        await start()
        mac.now = date("2026-12-22 08:59")
        await settle()
        #expect(service.offers.isEmpty)
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.offers.count == 1 })
        #expect(service.offers[0].setupID == setup.id && service.offers[0].reason == .schedule(minute: 540, late: false))
        #expect(service.offers[0].text == "Jam 9. Buka Ngoding?")
        service.dismiss(service.offers[0].id)
        for event in [MacEvent.clockChanged, .didWake, .clockChanged] { mac.send(event) }
        await settle()
        #expect(service.offers.isEmpty)
        // Not after a restart of Awet either, and again the next day.
        service.stop()
        let again = bench.again()
        defer { again.stop() }
        await start(again)
        #expect(again.offers.isEmpty)
        mac.now = date("2026-12-23 09:00")
        #expect(await eventually { again.offers.count == 1 })
    }

    @Test(arguments: [("2026-12-22 10:59", true), ("2026-12-22 11:01", false)])
    func `missed while asleep is offered after waking within two hours, never opened at once`(woke: String, offered: Bool) async {
        defer { done() }
        scheduled("Ngoding", .atOnce, [bench.app("test.editor")])
        await start()
        await bench.sleepNow()
        mac.now = date(woke)
        await bench.wake()
        if offered { #expect(await eventually { !service.offers.isEmpty }) } else { await settle() }
        #expect(service.offers.map(\.reason) == (offered ? [.schedule(minute: 540, late: true)] : []))
        #expect(!mac.isOpen("test.editor"))
    }

    @Test func `other days stay quiet, and a time that already passed today waits for its next day`() async {
        defer { done() }
        mac.now = date("2026-12-22 10:00")
        scheduled("Ngoding")
        scheduled("Kuliah", minute: 660, days: [3])
        await start()
        #expect(service.offers.isEmpty, "made at ten for nine o'clock")
        mac.now = date("2026-12-22 11:00")
        await settle()
        #expect(service.offers.isEmpty)
        mac.now = date("2026-12-23 11:00")
        #expect(await eventually { service.offers.count == 2 }, "nine is late but within two hours")
    }

    @Test func `a new time zone moves the schedule and never starts one day twice`() async {
        defer { done() }
        scheduled()
        await start()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.offers.count == 1 })
        service.dismiss(service.offers[0].id)
        // West: nine o'clock comes a second time on the same day.
        mac.zone = TimeZone(identifier: "Asia/Dubai")!
        mac.send(.clockChanged)
        mac.now = date("2026-12-22 09:00", "Asia/Dubai")
        await settle()
        #expect(service.offers.isEmpty)
        // East, the next day: nine there is two hours before nine at home.
        mac.zone = TimeZone(identifier: "Asia/Jayapura")!
        mac.send(.clockChanged)
        await settle()
        mac.now = date("2026-12-23 09:00", "Asia/Jayapura")
        #expect(await eventually { service.offers.count == 1 })
    }

    @Test func `a time skipped by summer time still comes`() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let night = date("2026-03-28 23:00", "Europe/Berlin")
        #expect(ScheduleWatch.next(days: [7], minute: 150, after: night, calendar: calendar) == date("2026-03-29 03:00", "Europe/Berlin"))
    }

    // MARK: Opening by itself

    @Test func `opening at once closes nothing and offers to close the rest`() async throws {
        defer { done() }
        mac.install("test.chat", running: true)
        let setup = scheduled("Ngoding", .atOnce, [bench.app("test.editor")])
        await start()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.offers.count == 1 })
        #expect(mac.isOpen("test.editor") && mac.isOpen("test.chat"))
        #expect(service.activeID == setup.id && service.lastReport?.automatic == true)
        #expect(service.offers[0].reason == .closeOthers([mac.installed["test.chat"]!]))
        let plan = try #require(await service.accept(service.offers[0].id))
        #expect(plan.opens.isEmpty && plan.closes.map(\.bundleID) == ["test.chat"])
        await service.open(plan)
        #expect(!mac.isOpen("test.chat") && service.offers.isEmpty)
    }

    @Test func `with the user's permission an automatic start closes too, but never running work`() async {
        defer { done() }
        mac.install("test.chat", running: true)
        mac.install("com.googlecode.iterm2", running: true)
        scheduled("Ngoding", .atOnce, [bench.app("test.editor")], mayClose: true)
        await start()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.lastReport != nil })
        #expect(!mac.isOpen("test.chat") && mac.isOpen("com.googlecode.iterm2"))
        #expect(service.lastReport?.closes.contains { $0.outcome == .runningWork([]) } == true)
    }

    @Test func `two at the same moment: one opens, the other is offered`() async {
        defer { done() }
        scheduled("Ngoding", .atOnce, [bench.app("test.editor")])
        let study = scheduled("Kuliah", .atOnce, [bench.app("test.music")])
        await start()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.lastReport != nil && !service.offers.isEmpty })
        await settle()
        #expect(mac.isOpen("test.editor") && !mac.isOpen("test.music"))
        #expect(service.offers.map(\.setupID) == [study.id])
    }

    @Test func `the second of two is offered even when the first is done at once`() async {
        defer { done() }
        mac.install("test.chat", running: true)
        // Nothing to open or look at, so this one ends while the other is still being planned.
        bench.save("Kosong") {
            $0.triggers = [SetupTrigger(kind: .schedule(days: Self.weekdays, minute: 540), start: .atOnce)]
            $0.closesOthers = false
        }
        let study = scheduled("Kuliah", .atOnce, [bench.app("test.music")])
        mac.planDelay = 0.2
        await start()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.lastReport != nil })
        try? await Task.sleep(for: .milliseconds(700))
        #expect(!mac.isOpen("test.music") && service.offers.map(\.setupID) == [study.id])
    }

    @Test func `a trigger during a switch waits until the switch is over`() async {
        defer { done() }
        let first = bench.save("Bengkel", [bench.app("test.chat"), bench.app("test.viewer")])
        let coding = scheduled("Ngoding", .atOnce, [bench.app("test.editor")])
        await start()
        let mac = mac, service = service, seen = Seen()
        mac.duringLaunch = {
            guard mac.now < date("2026-12-22 09:00") else { return }
            mac.now = date("2026-12-22 09:00")
            // Time for the schedule to notice while this app is still opening.
            Thread.sleep(forTimeInterval: 0.2)
            DispatchQueue.main.sync { MainActor.assumeIsolated { seen.offers = service.offers.count; seen.waiting = service.waitingOffers.count } }
        }
        let report = await bench.open(first)
        #expect(report?.items.map(\.outcome) == [.opened, .opened])
        #expect(seen.offers == 0 && seen.waiting == 1)
        #expect(service.offers.map(\.setupID) == [coding.id])
        #expect(!mac.isOpen("test.editor") && service.activeID == first.id)
    }
    @MainActor private final class Seen { nonisolated init() {}; var offers = -1, waiting = -1 }

    @Test func `a second switch cannot start during the first`() async throws {
        defer { done() }
        let one = bench.save("Ngoding", [bench.app("test.editor")]), two = bench.save("Kuliah", [bench.app("test.music")])
        let first = try #require(await service.plan(for: one.id)), second = try #require(await service.plan(for: two.id))
        async let a = service.open(first)
        async let b = service.open(second)
        #expect(await [a, b].compactMap { $0 }.count == 1)
    }

    // MARK: Devices and Wi-Fi

    private func connected() -> [WorkSetup] {
        [bench.save("Meja") { $0.triggers = [SetupTrigger(kind: .display(DisplayReference(id: "meja", name: "Meja")))] },
         bench.save("Arsip") { $0.triggers = [SetupTrigger(kind: .disk(DiskReference(id: "D1", name: "Arsip")))] },
         bench.save("Kantor") { $0.triggers = [SetupTrigger(kind: .wifi(name: "Kantor"))] }]
    }
    private let desk = FakeMac.screen("meja", CGRect(x: 1440, y: 0, width: 1920, height: 1080))
    private func plugIn() {
        mac.screens.append(desk)
        mac.drives = [DiskReference(id: "D1", name: "Arsip")]
        mac.network = .network("Kantor")
        for event in [MacEvent.displays, .disks, .wifi] { mac.send(event) }
    }
    private func unplug() {
        mac.screens.removeLast()
        (mac.drives, mac.network) = ([], .off)
        for event in [MacEvent.displays, .disks, .wifi] { mac.send(event) }
    }
    private func dismissAll() { service.offers.forEach { service.dismiss($0.id) } }

    @Test func `each connection offers once`() async {
        defer { done() }
        mac.network = .off
        let all = connected()
        await start()
        plugIn()
        #expect(await eventually { service.offers.count == 3 })
        #expect(Set(service.offers.map(\.setupID)) == Set(all.map(\.id)))
        dismissAll()
        for event in [MacEvent.displays, .disks, .wifi, .displays] { mac.send(event) }
        await settle()
        #expect(service.offers.isEmpty, "still the same connection")
        unplug()
        // Plugged in again before Awet saw it go, it would be the same connection.
        #expect(await eventually { service.surroundings == Surroundings() })
        mac.now = mac.now.addingTimeInterval(3600)
        plugIn()
        #expect(await eventually { service.offers.count == 3 })
        // Gone again: an offer for it makes no sense any more.
        unplug()
        #expect(await eventually { service.offers.isEmpty })
    }

    @Test func `a dock with a display and a disk opens its setup once and never offers it again`() async {
        defer { done() }
        mac.install("test.chat", running: true)
        bench.save("Meja", [bench.app("test.editor")]) {
            $0.triggers = [
                SetupTrigger(kind: .display(DisplayReference(id: "meja", name: "Meja")), start: .atOnce),
                SetupTrigger(kind: .disk(DiskReference(id: "D1", name: "Arsip")), start: .atOnce),
            ]
            $0.closesOthers = true
        }
        mac.planDelay = 0.2
        await start()
        mac.screens.append(desk)
        mac.send(.displays)
        try? await Task.sleep(for: .milliseconds(80))
        mac.drives = [DiskReference(id: "D1", name: "Arsip")]
        mac.send(.disks)
        #expect(await eventually { service.lastReport != nil })
        try? await Task.sleep(for: .milliseconds(900))
        #expect(mac.log.filter { $0 == "launch test.editor" }.count == 1)
        #expect(!mac.log.contains("forward test.editor"), "not opened a second time")
        #expect(service.offers.map(\.reason) == [.closeOthers([mac.installed["test.chat"]!])])
    }

    @Test func `what is connected when Awet starts, or when the trigger is made, is not new`() async {
        defer { done() }
        plugIn()
        let all = connected()
        await start()
        for event in [MacEvent.displays, .disks, .wifi] { mac.send(event) }
        await settle()
        #expect(service.offers.isEmpty)
        #expect(service.surroundings == Surroundings(displays: [desk.reference], disks: mac.drives, wifi: "Kantor"))
        service.save(all[0])
        mac.send(.displays)
        await settle()
        #expect(service.offers.isEmpty)
    }

    @Test func `a permission given later and a short drop are not a new Wi-Fi`() async {
        defer { done() }
        _ = connected()
        await start()
        mac.network = .network("Kantor")
        bench.desk.granted.insert(.location)
        bench.desk.onChange?()
        #expect(await eventually { service.surroundings.wifi == "Kantor" })
        #expect(service.offers.isEmpty)
        mac.network = .off
        mac.send(.wifi)
        await settle()
        mac.now = mac.now.addingTimeInterval(30)
        mac.network = .network("Kantor")
        mac.send(.wifi)
        await settle()
        #expect(service.offers.isEmpty)
    }

    @Test func `sleep drops connections without making them new, but a new place after waking counts`() async {
        defer { done() }
        plugIn()
        _ = connected()
        await start()
        await bench.sleepNow()
        unplug()
        await settle()
        mac.now = mac.now.addingTimeInterval(1800)
        plugIn()
        await bench.wake()
        await settle()
        #expect(service.offers.isEmpty)

        unplug()
        await settle()
        await bench.sleepNow()
        mac.now = mac.now.addingTimeInterval(7200)
        plugIn()
        mac.send(.didWake)
        #expect(await eventually { service.offers.count == 3 })
    }

    @Test func `permissions are asked only on request and lead to Settings the second time`() {
        defer { done() }
        #expect(service.permissions == [.accessibility: .granted, .location: .notAsked])
        #expect(bench.desk.requests.isEmpty)
        service.request(.location)
        #expect(service.permissions[.location] == .denied)
        bench.again().request(.location)
        #expect(bench.desk.requests.map(\.askedBefore) == [false, true])
    }

    // MARK: A setup nobody ended with "Selesai"

    @Test func `the active setup is offered again once all its apps are closed`() async {
        defer { done() }
        let setup = scheduled("Ngoding", .offer, [bench.app("test.editor")])
        await start()
        _ = await bench.open(setup)
        mac.now = date("2026-12-22 09:00")
        await settle()
        #expect(service.offers.isEmpty, "it is open")
        mac.vanish("test.editor")
        mac.now = date("2026-12-23 09:00")
        #expect(await eventually { service.offers.map(\.setupID) == [setup.id] })
    }

    @Test func `the active setup opens by itself again once all its apps are closed`() async {
        defer { done() }
        let setup = scheduled("Ngoding", .atOnce, [bench.app("test.editor")])
        await start()
        _ = await bench.open(setup)
        mac.vanish("test.editor")
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { mac.isOpen("test.editor") })
    }
}
