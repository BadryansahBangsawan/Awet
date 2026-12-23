import AppKit
import Testing
@testable import AwetUI

/// A window that macOS calls visible or not, as told.
private final class ToldWindow: NSWindow {
    var isSeen = true { didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) } }
    override var occlusionState: NSWindow.OcclusionState { isSeen ? .visible : [] }
}

@MainActor
@Suite(.serialized)
struct ScreenPresenceTests {
    private func watching(_ screen: ScreenPresence, _ work: (ToldWindow, () -> [Bool]) -> Void) {
        let before = ScreenPresence.shared
        ScreenPresence.shared = screen
        defer { ScreenPresence.shared = before }
        let window = ToldWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var heard: [Bool] = []
        let sight = WindowSight(window) { heard.append($0) }
        withExtendedLifetime(sight) { work(window) { heard } }
    }

    @Test func aWindowBehindTheLockIsNotSeenAlthoughMacOSSaysSo() {
        let screen = ScreenPresence(asleep: false, locked: false)
        watching(screen) { window, heard in
            #expect(heard().isEmpty)
            screen.note(locked: true)
            #expect(heard() == [false])
            // Covered and uncovered behind the lock says nothing new.
            window.isSeen = false
            window.isSeen = true
            #expect(heard() == [false])
            screen.note(locked: false)
            #expect(heard() == [false, true])
        }
    }

    @Test func aWindowOpenedBehindTheLockRestsAtOnce() {
        watching(ScreenPresence(asleep: false, locked: true)) { _, heard in #expect(heard() == [false]) }
    }

    @Test func coveringAndUncoveringStillCounts() {
        watching(ScreenPresence(asleep: false, locked: false)) { window, heard in
            window.isSeen = false
            window.isSeen = true
            #expect(heard() == [false, true])
        }
    }
}
