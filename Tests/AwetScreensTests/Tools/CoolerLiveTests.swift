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

        init() {
            _ = NSApplication.shared
            navigator.open(.tools)
            var services = Demo.services()
            services.cooler = cooler
            services.system = mac
            services.preferences.onboardingDone = true
            let host = NSHostingView(rootView: ShellView(services: services, navigator: navigator, reduceMotion: true))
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
}
