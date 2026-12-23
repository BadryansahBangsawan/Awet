import AppKit
import AwetCore
import AwetUI
import SwiftUI
import Testing

@testable import AwetScreens

/// The list of project folders in a real window off the screen, with real mouse events.
@MainActor
@Suite(.serialized)
struct ProjectFolderLiveTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @Test func foldersAreTakenOffTheListUntilThePageAsksForOne() async {
        _ = NSApplication.shared
        let cleanup = DemoCleanup(), navigator = Navigator()
        cleanup.projectFolders = [ProjectFolder(path: "/Volumes/SSD/Proyek"), ProjectFolder(path: "/Volumes/SSD/Arsip")]
        navigator.open(.cleanup)
        let services = Demo.services(cleanup: cleanup)
        services.preferences.onboardingDone = true
        let host = NSHostingView(rootView: ShellView(services: services, navigator: navigator, reduceMotion: true))
        host.frame = CGRect(origin: .zero, size: Metrics.windowSize)
        host.safeAreaRegions = []
        let window = KeyWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        defer { window.close() }

        /// `x` and `y` count from the top left, as in the design.
        func click(_ x: CGFloat, _ y: CGFloat) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: Metrics.windowSize.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                else { return }
                window.sendEvent(event)
                try? await Task.sleep(for: .seconds(0.03))
            }
            try? await Task.sleep(for: .seconds(0.4))
        }
        try? await Task.sleep(for: .seconds(0.5))

        // The Proyek tile, the folder button, then the cross of the first folder.
        await click(572, 130)
        await click(774, 84)
        await click(552, 270)
        #expect(cleanup.projectFolders.map(\.path) == ["/Volumes/SSD/Arsip"])
        // "Selesai" closes the card: the same place is then no cross anymore.
        await click(487, 347)
        await click(552, 292)
        #expect(cleanup.projectFolders.count == 1)
        await click(774, 84)
        await click(552, 292)
        #expect(cleanup.projectFolders.isEmpty)
    }
}
