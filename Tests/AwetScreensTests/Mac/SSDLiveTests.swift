import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing

@testable import AwetScreens

/// The page in a real window off the screen, with real mouse events.
@MainActor
@Suite(.serialized)
struct SSDLiveTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @MainActor
    private struct Stage {
        let window: NSWindow
        let storage = FakeStorage()
        let navigator = Navigator()

        init() {
            _ = NSApplication.shared
            navigator.open(.mac, page: "ssd")
            let services = Demo.services(storage: storage)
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

    @Test func thePageHoldsAWatchTokenOnlyWhileItIsOnScreen() async {
        let stage = Stage()
        await stage.until { stage.storage.watchers == 1 }
        #expect(stage.storage.watchers == 1)
        stage.navigator.open(.mac, page: "performance")
        await stage.until { stage.storage.watchers == 0 }
        #expect(stage.storage.watchers == 0)
        stage.window.close()
    }

    @Test func clicksGoFromTheDiskToSafeToUnplug() async {
        let stage = Stage()
        await stage.rest()
        // The external disk on the shelf, then "Cabut SSD".
        await stage.click(588, 424)
        await stage.click(606, 462)
        #expect(stage.storage.ejects == 1 && stage.storage.ejection?.state == .ejected)
        // Back forgets the finished eject.
        await stage.click(126, 32)
        #expect(stage.storage.ejection == nil)
        stage.window.close()
    }

    @Test func aJarOpensItsCardAndLeavesTheAppAlone() async {
        let stage = Stage()
        await stage.rest()
        await stage.click(624, 137)
        // "Biarkan" on the card.
        await stage.click(265, 448)
        await stage.rest()
        #expect(stage.storage.ignoredApps.count == 1)
        stage.window.close()
    }
}
