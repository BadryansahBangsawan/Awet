import Testing
import Foundation

@testable import AwetEngine

/// The Leftovers page called itself "Orphaned Files" above the heading, and it
/// counted before it had looked: a fresh page said "Orphaned Files (0)". The
/// eyebrow now uses the screen's name and shows no number until a scan
/// finished.
@Suite(.serialized) final class LeftoversTitleTests {
    @Test func beforeAScanThereIsNoNumber() {
        let title = LeftoversTitle.text(count: 0, scanned: false)
        #expect((title) == ("Leftovers"))
        #expect(!(title.contains("(")), "A count appeared before the scan: \(title)")
        #expect(!(title.contains("0")), "A count appeared before the scan: \(title)")
    }

    @Test func afterAScanTheCountIsShown() {
        #expect((LeftoversTitle.text(count: 0, scanned: true)) == ("Leftovers (0)"))
        #expect((LeftoversTitle.text(count: 1, scanned: true)) == ("Leftovers (1)"))
        #expect((LeftoversTitle.text(count: 128, scanned: true)) == ("Leftovers (128)"))
    }

}
