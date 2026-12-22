import Foundation
import Testing
@testable import AwetScreens

struct SearchIndexTests {
    private func find(_ query: String, in names: [String]) -> [String] {
        SearchIndex(names.map { SearchIndex.Entry(id: $0, name: $0) }).search(query)
    }

    @Test func prefixBeatsWordStartBeatsInside() {
        #expect(find("note", in: ["Keynote", "My Notes", "Notes", "Safari"]) == ["Notes", "My Notes", "Keynote"])
    }

    @Test func aShorterNameWinsATie() {
        #expect(find("spo", in: ["Spotlight Studio", "Spotify"]) == ["Spotify", "Spotlight Studio"])
        #expect(find("app", in: ["Apple", "App"]) == ["App", "Apple"])
    }

    @Test(arguments: ["cafe", "CAFÉ", "Café", "  café "]) func caseAndAccentsDoNotCount(query: String) {
        #expect(find(query, in: ["Café Müller", "Safari"]) == ["Café Müller"])
    }

    @Test func punctuationSplitsWords() {
        #expect(find("us", in: ["Status", "zoom.us"]) == ["zoom.us", "Status"])
        #expect(find("zoom us", in: ["zoom.us"]) == ["zoom.us"])
    }

    @Test func everyWordHasToMatchInAnyOrder() {
        #expect(find("studio visual", in: ["Visual Studio Code", "Android Studio"]) == ["Visual Studio Code"])
    }

    @Test func aliasFindsTheEntryButTheNameWins() {
        let index = SearchIndex([
            SearchIndex.Entry(id: "page", name: "Riwayat", aliases: ["History"]), SearchIndex.Entry(id: "app", name: "History Book Reader"),
        ])
        #expect(index.search("hist") == ["app", "page"])
        #expect(index.search("riw") == ["page"])
    }

    @Test func blankAndUnknownFindNothing() {
        #expect(find("", in: ["Safari"]).isEmpty && find("  .", in: ["Safari"]).isEmpty && find("qwerty", in: ["Safari"]).isEmpty)
    }

    @Test func otherScriptsMatch() { #expect(find("微", in: ["微信", "QQ"]) == ["微信"]) }

    @Test func fiveHundredAppsStayUnderFiveMilliseconds() {
        let parts = ["Studio", "Café", "Player", "Notes", "Remote", "Photo", "Editor", "Cloud", "Meeting", "Terminal"]
        var entries = (0..<499).map { i in
            SearchIndex.Entry(id: "\(i)", name: "\(parts[i % 10]) \(parts[i / 10 % 10]) \(i)", aliases: ["contoh \(parts[(i + 3) % 10])"])
        }
        entries.append(SearchIndex.Entry(id: "long", name: String(repeating: "Panjang sekali namanya ", count: 40) + "akhir"))
        let index = SearchIndex(entries)
        var worst = Duration.zero
        for query in ["p", "ph", "pho", "photo", "photo e", "akhir", "o", "zzzz", "studio café"] {
            // The best of five leaves out what other builds on this Mac do to one run.
            let best = (0..<5).map { _ in ContinuousClock().measure { _ = index.search(query) } }.min() ?? .zero
            worst = max(worst, best)
        }
        print("500 apps, slowest keystroke: \(worst)")
        #expect(index.search("akhir") == ["long"])
        #expect(worst < .milliseconds(5))
    }
}
