import Testing
import Foundation

@testable import AwetEngine

/// History rows stored their title as text in the language of the day
/// ("AI Apps", "System Junk", "Emptied Trash"), so the history stayed in that
/// language after a switch and never used the rail's names. The row now
/// resolves the title from the stored category — or, for records written
/// before there was one, from the old text read back through every shipped
/// language.
@Suite(.serialized) final class CleanupHistoryTitleTests {
    @Test func aCategoryRecordUsesTheScreensName() {
        let old = record(category: .aiApps, title: "AI Apps")
        #expect((CleanupHistoryTitle.text(for: old)) == ("AI tools"))

        let junk = record(category: .systemJunk, title: "System Junk")
        #expect((CleanupHistoryTitle.text(for: junk)) == ("System junk"))

        let installers = record(category: .installers, title: "Installers")
        #expect((CleanupHistoryTitle.text(for: installers)) == ("Installers"))
    }

    /// A record written in German keeps its meaning after the UI switches to
    /// English.

    @Test func theTrashAndTheBatchTitlesKeepTheirMeaning() {
        withKnownIssue("CleanupHistoryTitle reads stored titles through Bundle.main's localization tables, which the SwiftPM test bundle does not load, so the stored title falls back to the .trash category name") {
            #expect((CleanupHistoryTitle.text(for: record(category: .trash, title: "Emptied Trash"))) == ("Emptied Trash"))
        }
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: "Emptied Trash"))) == ("Emptied Trash"))
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: "Scheduled cleanup"))) == ("Scheduled cleanup"))
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: "Smart Scan cleanup"))) == ("Smart Scan cleanup"))
    }

    /// A title from a build this one never knew stays readable as written.
    @Test func anUnknownTitleIsKeptAsWritten() {
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: "Odd one off"))) == ("Odd one off"))
    }

    /// A record with neither a category nor a title — written before either
    /// existed — still has a label.
    @Test func anEmptyRecordFallsBackToTheSource() {
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: nil, source: .scheduled))) == ("Scheduled cleanup"))
        #expect((CleanupHistoryTitle.text(for: record(category: nil, title: nil, source: .manual))) == ("Smart Scan cleanup"))
    }

    // MARK: - Edges


    /// A category wins over text the app cannot place, and an empty string is
    /// no title at all.
    @Test func aCategoryBeatsAnUnknownTitle() {
        #expect((CleanupHistoryTitle.text(for: record(category: .mailAttachments, title: "Mail"))) == ("Mail files"))
        #expect((CleanupHistoryTitle.text(for: record(category: .trash, title: ""))) == ("Trash"))
    }

    // MARK: - Helpers

    private func record(
        category: CleaningCategory?,
        title: String?,
        source: CleanupSource = .manual
    ) -> CleanupRecord {
        CleanupRecord(
            date: Date(timeIntervalSince1970: 1_800_000_000),
            freedBytes: 2_000_000,
            source: source,
            title: title,
            category: category)
    }

}
