import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing

@testable import AwetScreens

/// The page in a real window off the screen, with real mouse events.
@MainActor
@Suite(.serialized)
struct CoolerLiveTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @MainActor
    private struct Stage {
        let window: NSWindow
        let cooler = CountingCooler()
        let mac = CountingMac()
        let navigator = Navigator()
        /// The page's own, so a test can see which page is open and drafts never leak between tests.
        let model = CoolerPageModel()

        init() {
            _ = NSApplication.shared
            navigator.open(.tools)
            var services = Demo.services()
            services.cooler = cooler
            services.system = mac
            services.preferences.onboardingDone = true
            let registry = RoomRegistry()
            ToolsRooms.register(in: registry)
            registry.add(.tools, id: "cooler", title: "Pendingin", icon: .fan) { [model] in CoolerPage(model: model) }
            registry.add(.mac, id: "performance") { Color.clear }
            let host = NSHostingView(
                rootView: ShellView(services: services, registry: registry, navigator: navigator, reduceMotion: true))
            host.frame = CGRect(origin: .zero, size: Metrics.windowSize)
            host.safeAreaRegions = []
            window = KeyWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
            window.orderBack(nil)
        }

        /// `x` and `y` count from the top left, as in the design.
        func click(_ x: CGFloat, _ y: CGFloat) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: Metrics.windowSize.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                else { return }
                window.sendEvent(event)
                await rest(0.03)
            }
            await rest(0.3)
        }
        /// A busy Mac draws late, so wait for what happens and not for a time.
        func until(_ isTrue: () -> Bool) async {
            for _ in 0..<400 where !isTrue() { await rest(0.025) }
        }
        func rest(_ seconds: Double = 0.5) async { try? await Task.sleep(for: .seconds(seconds)) }
    }

    @Test func thePageWatchesOnlyWhileItIsOnScreen() async {
        let stage = Stage()
        await stage.until { stage.cooler.watchers == 1 && stage.mac.watchers == 1 }
        #expect(stage.cooler.watchers == 1 && stage.mac.watchers == 1)
        stage.navigator.open(.mac, page: "performance")
        await stage.until { stage.cooler.watchers == 0 }
        #expect(stage.cooler.watchers == 0)
        stage.window.close()
    }

    @Test func aClickOnMaksimalTellsTheCooler() async {
        let stage = Stage()
        await stage.until { stage.cooler.watchers == 1 }
        await stage.rest()
        await stage.click(377, 342)
        #expect(stage.cooler.modes == [.maximum])
        stage.window.close()
    }

    /// On the page and on the empty screen.
    @Test(arguments: [(CoolerLink.reconnecting, 488.0, 230.0), (.guardFailed, 414, 294)])
    func aClickOnUdahDicabutTakesTheWarningAway(_ link: CoolerLink, _ x: Double, _ y: Double) async {
        let stage = Stage()
        stage.cooler.link = link
        stage.cooler.holds = [.outOfReach]
        await stage.until { stage.cooler.watchers == 1 }
        await stage.rest()
        await stage.click(x, y)
        #expect(stage.cooler.unplugged == 1 && stage.cooler.holds.isEmpty)
        stage.window.close()
    }

    @Test func aWindowThatCannotBeSeenLetsGoOfTheCooler() async {
        let stage = Stage()
        await stage.until { stage.cooler.watchers == 1 }
        // A window off the screen is not visible; telling it that this changed is what macOS does for a covered one.
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: stage.window)
        await stage.until { stage.cooler.watchers == 0 }
        #expect(stage.cooler.watchers == 0 && stage.mac.watchers == 0)
        stage.window.close()
    }

    @Test(arguments: [CoolerLink.notFound, .guardFailed]) func theButtonLooksForTheCoolerAgain(_ link: CoolerLink) async {
        let stage = Stage()
        stage.cooler.link = link
        await stage.rest()
        await stage.click(188, 230)
        #expect(stage.cooler.searches == 1)
        stage.window.close()
    }

    @Test(arguments: [CoolerLink.bluetoothOff, .noPermission]) func theButtonOpensTheBluetoothSettings(_ link: CoolerLink) async {
        let stage = Stage()
        stage.cooler.link = link
        await stage.rest()
        await stage.click(188, 230)
        #expect(stage.cooler.settingsOpened == 1)
        stage.window.close()
    }

    @Test func thePlaceMenuChoosesTheAir() async {
        let stage = Stage()
        await stage.rest()
        await stage.click(721, 342)
        await stage.click(630, 448)
        #expect(stage.cooler.airs == [.weather])
        stage.window.close()
    }

    @Test func theHeroAsksForTheLocationWhenTheWeatherNeedsIt() async {
        let stage = Stage()
        stage.cooler.forgetLocationPermission()
        await stage.rest()
        await stage.click(422, 246)
        #expect(stage.cooler.locationRequests == 1)
        stage.window.close()
    }

    @Test func aLostCoolerCanStillBeSwitchedOff() async {
        let stage = Stage()
        stage.cooler.link = .reconnecting
        await stage.rest()
        await stage.click(487, 342)
        #expect(stage.cooler.modes == [.off])
        stage.window.close()
    }

    @Test func theRulesButtonOpensTheRulesAndBackReturns() async {
        let stage = Stage()
        await stage.rest()
        await stage.click(561, 342)
        #expect(stage.model.place == .rules)
        await stage.click(126, 32)
        #expect(stage.model.place == .home)
        stage.window.close()
    }

    @Test func pakaiAturanIniSendsTheDraftAndNothingBefore() async {
        let stage = Stage()
        stage.model.open(.rules)
        stage.model.edit(stage.cooler) { $0.steps = [52, 57, 64, 70, 75] }
        await stage.rest()
        #expect(stage.cooler.ruled.isEmpty)
        await stage.click(186, 551)
        #expect(stage.cooler.ruled.map(\.steps) == [[52, 57, 64, 70, 75]])
        stage.window.close()
    }

    @Test func leavingAChangedDraftAsks() async {
        let stage = Stage()
        stage.model.open(.rules)
        stage.model.edit(stage.cooler) { $0.light = false }
        await stage.rest()
        await stage.click(126, 32)
        #expect(stage.model.asksDiscard && stage.model.place == .rules)
        stage.window.close()
    }

    @Test func aDraftSurvivesAVisitToAnotherRoom() async {
        let stage = Stage()
        stage.model.open(.rules)
        stage.model.edit(stage.cooler) { $0.light = false }
        await stage.until { stage.cooler.watchers == 1 }
        stage.navigator.open(.mac, page: "performance")
        await stage.until { stage.cooler.watchers == 0 }
        #expect(stage.model.place == .rules && stage.model.isChanged(stage.cooler))
        stage.window.close()
    }

    @Test(arguments: [(CoolerPage.rulesRequest, CoolerPageModel.Place.rules), (CoolerPage.placesRequest, .places)])
    func searchOpensThePageEvenWithoutACooler(_ request: String, _ place: CoolerPageModel.Place) async {
        let stage = Stage()
        stage.cooler.link = .guardFailed
        await stage.rest()
        stage.navigator.open(.tools, page: "cooler", request: request)
        await stage.until { stage.model.place == place }
        #expect(stage.model.place == place)
        stage.window.close()
    }

    @Test func thePlaceMenuOpensAllPlacesAndACardChoosesItsAir() async {
        let stage = Stage()
        await stage.rest()
        await stage.click(721, 342)
        await stage.click(630, 516)
        #expect(stage.model.place == .places)
        // The card of "Kampus", then "Ikut cuaca" on the card over the page.
        await stage.click(624, 420)
        #expect(stage.model.openPlace == "Kampus")
        await stage.click(404, 316)
        #expect(stage.cooler.airs == [.weather] && stage.cooler.airNames == ["Kampus"])
        stage.window.close()
    }

    /// On Tempat (the three choices under the hero) and in the place menu.
    @Test(arguments: [true, false]) func withoutAWiFiNameAndPermissionTheAirCanStillBeChosen(_ onTempat: Bool) async {
        let stage = Stage()
        stage.cooler.forgetLocationPermission()
        if onTempat { stage.model.open(.places) }
        await stage.rest()
        if onTempat {
            await stage.click(283, 344)
        } else {
            await stage.click(721, 342)
            await stage.click(630, 414)
        }
        #expect(stage.cooler.airs == [.airConditioned] && stage.cooler.airNames == [nil])
        stage.window.close()
    }
}
