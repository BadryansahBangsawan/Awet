import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing
@testable import AwetScreens

/// Sends real mouse and key events to a window off the screen.
@MainActor
@Suite(.serialized)
struct LiveWindowTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @MainActor
    private struct Stage {
        let window: NSWindow
        let services: AppServices
        let navigator: Navigator

        init(_ given: DemoBattery? = nil, room: Room, still: Bool) {
            _ = NSApplication.shared
            services = Demo.services(battery: given ?? DemoBattery())
            services.preferences.onboardingDone = true
            navigator = Navigator()
            navigator.open(room)
            let host = NSHostingView(rootView: ShellView(services: services, navigator: navigator, reduceMotion: still))
            host.frame = CGRect(origin: .zero, size: Metrics.windowSize)
            host.safeAreaRegions = []
            window = KeyWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
            window.orderBack(nil)
        }

        /// `point` counts from the top left, as in the design.
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) async {
            let place = CGPoint(x: point.x, y: Metrics.windowSize.height - point.y)
            guard let event = NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return }
            window.sendEvent(event)
            await rest(0.03)
        }
        func click(_ x: CGFloat, _ y: CGFloat) async {
            await mouse(.leftMouseDown, CGPoint(x: x, y: y))
            await mouse(.leftMouseUp, CGPoint(x: x, y: y))
            await rest(0.2)
        }
        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    }

    @Test(arguments: [true, false]) func railOpensRooms(still: Bool) async {
        let stage = Stage(room: .summary, still: still)
        await stage.rest(0.4)
        await stage.click(50, 150)
        #expect(stage.navigator.room == .battery)
        await stage.click(50, 218)
        #expect(stage.navigator.room == .cleanup)
        stage.window.close()
    }

    @Test(arguments: [true, false]) func powerFlowChoosesAndLeavesAMode(still: Bool) async {
        let stage = Stage(room: .battery, still: still)
        await stage.rest(0.4)
        // Object centres from the design: plug, battery, "100", first valve.
        for (x, y, mode) in [(172.0, 326.0, PowerMode.adapterOnly), (656, 326, .batteryOnly), (751, 317, .chargeToFull), (293, 335, .batteryOnly)] {
            await stage.click(x, y)
            #expect(stage.services.battery.status?.mode == mode)
            await stage.click(x, y)
            #expect(stage.services.battery.status?.mode == .normal)
        }
        stage.window.close()
    }
}
