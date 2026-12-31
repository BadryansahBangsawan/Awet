import AppKit
import AwetCooler
import AwetCore
import AwetIsland
import AwetScreens
import Foundation
import Testing
@testable import AwetApp

@MainActor
struct CoolerCompositionTests {
    @Test func theGuardLiesBesideTheApp() {
        let app = URL(fileURLWithPath: "/Applications/Awet.app/Contents/MacOS/Awet")
        #expect(Composition.coolerGuard(beside: app).path == "/Applications/Awet.app/Contents/MacOS/awet-cooler")
    }

    @MainActor
    private final class Sent: NoticeSender {
        var notices: [Notice] = []
        func requestPermission() {}
        func send(_ notice: Notice) { notices.append(notice) }
    }

    /// Never started, so nothing runs and no guard is launched.
    private func liveCooler() -> LiveCoolerService {
        struct NoChip: ChipThermometer { func read() -> ChipTemperature? { nil } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-cooler-test")
        return LiveCoolerService(
            program: URL(fileURLWithPath: "/nonexistent"), folder: folder, chip: NoChip(), power: { CoolerPower(batteryC: nil, hasCharger: true) },
            defaults: MemoryDefaults())
    }

    private func told(
        _ notice: CoolerNotice, attended: Bool, switchOn: Bool = true, notifications: Bool = true
    ) -> (companion: [CoolerNews], mac: [Notice]) {
        let cooler = liveCooler()
        var services = Demo.services()
        services.cooler = cooler
        services.preferences = Preferences(defaults: MemoryDefaults())
        services.preferences.notifications = notifications
        let switches = StorageNoticeSwitches(defaults: MemoryDefaults())
        switches.setCooler(switchOn)
        let sent = Sent()
        var heard: [CoolerNews] = []
        Composition.followCooler(services, sender: sent, switches: switches) { news in
            heard.append(news)
            return attended
        }
        cooler.onNotice?(notice)
        return (heard, sent.notices)
    }

    @Test func oneEventOneVoice() {
        let island = told(.dew, attended: true)
        #expect(island.companion.map(\.title) == ["Udara lembap, dinginnya saya tahan"])
        #expect(island.mac.isEmpty)
        let mac = told(.dew, attended: false)
        #expect(mac.mac.map(\.body) == ["Udara lembap, dinginnya saya tahan"])
        #expect(mac.mac.first?.kind.place.room == .tools)
        #expect(told(.dew, attended: false, notifications: false).mac.isEmpty)
    }

    @Test(arguments: [CoolerNotice.dew, .weakAdapter, .chipUnreadable, .noEffect])
    func switchedOffItIsToldNowhere(notice: CoolerNotice) {
        let off = told(notice, attended: false, switchOn: false)
        #expect(off.companion.isEmpty && off.mac.isEmpty)
    }

    @Test func aFailedGuardAlwaysReachesTheMac() {
        for (attended, on, notifications) in [(true, true, true), (false, false, false), (true, false, false)] {
            let result = told(.guardFailed, attended: attended, switchOn: on, notifications: notifications)
            #expect(result.companion.count == 1)
            #expect(result.mac.map(\.body) == ["Pendingin nggak bisa saya atur. Cabut dayanya kalau masih dingin."])
        }
    }

    @Test func aCoolerOutOfReachAlwaysReachesTheMac() {
        for (attended, on, notifications) in [(true, true, true), (false, false, false), (true, false, false)] {
            let result = told(.outOfReach, attended: attended, switchOn: on, notifications: notifications)
            #expect(result.companion.map(\.title) == ["Koneksi ke pendingin putus"])
            #expect(result.mac.map(\.body) == ["Koneksi ke pendingin putus. Cabut dayanya kalau masih dingin."])
        }
    }

    /// Quitting while it cools asks nothing and waits for nothing: the guard turns the cooler off by itself.
    @Test func quittingDoesNotHoldTheAppBack() {
        let services = Demo.services()
        let delegate = AppDelegate(services: services, demo: true, reduceMotion: nil)
        #expect(!delegate.responds(to: #selector(NSApplicationDelegate.applicationShouldTerminate(_:))))
    }

    @Test func theDemoHasNoRealCooler() {
        let services = Composition.services(demo: true)
        Composition.start(services)
        #expect(services.cooler is DemoCooler)
        Composition.stop(services)
    }
}
