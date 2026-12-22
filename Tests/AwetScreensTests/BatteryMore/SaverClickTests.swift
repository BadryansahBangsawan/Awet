import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing
@testable import AwetScreens

/// Clicks through the Hemat daya page in a window off the screen, at the places of the approved design.
/// Not named "Live": beside the search tests in one process its window disturbed their keys.
@MainActor
@Suite(.serialized)
struct SaverClickTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @Test func switchRemoveAddAndLowPower() async {
        _ = NSApplication.shared
        let battery = DemoBattery(watts: -19, phase: .batteryOnly)
        let saver = DemoSaver()
        let services = Demo.services(battery: battery, saver: saver)
        services.preferences.onboardingDone = true
        let navigator = Navigator()
        navigator.open(.battery, page: "saver")
        let host = NSHostingView(rootView: ShellView(services: services, navigator: navigator, reduceMotion: true))
        host.frame = CGRect(origin: .zero, size: Metrics.windowSize)
        host.safeAreaRegions = []
        let window = KeyWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        defer { window.close() }

        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        /// `x` and `y` count from the top left, as in the design.
        func click(_ x: CGFloat, _ y: CGFloat) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: Metrics.windowSize.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                else { return }
                window.sendEvent(event)
                await rest(0.05)
            }
            await rest(0.4)
        }
        func isOn() -> Bool? { saver.apps.first { $0.name == "Spotify" }?.isOn }
        await rest(0.6)

        await click(635, 482)
        #expect(isOn() == true, "the switch beside the fourth jar")
        await click(635, 482)
        #expect(isOn() == false)

        await click(574, 460)
        await click(336, 408)
        #expect(saver.apps.map(\.name) == ["Google Chrome", "Discord", "Slack"], "Keluarkan on the card of the fourth jar")

        await click(588, 457)
        await click(312, 210)
        #expect(saver.apps.last?.name == "Brave", "the plus, then the first app of the picker")
        #expect(saver.apps.last?.isOn == false)

        await click(193, 92)
        #expect(battery.lowPowerModeBelow == nil, "the Hemat daya button on the tank")
    }
}
