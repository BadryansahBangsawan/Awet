import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct SearchModelTests {
    private let services = Demo.services()
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults.temporary())
    }

    private func model(_ query: String = "", apps: [AppInfo]? = nil) -> SearchModel {
        let model = SearchModel(query: query, defaults: defaults)
        model.update(apps: apps ?? services.apps.apps.value ?? [], groups: services.cleanup.groups)
        return model
    }

    @Test func anAppStandsBesideItsCacheAndUninstall() {
        let model = model("spo")
        #expect(model.rows.first?.map(\.title) == ["Spotify", "1,32 GB", "Hapus"])
        #expect(model.selection?.title == "Spotify")
    }

    @Test func aProtectedAppHasNoUninstallAndNoCacheMeansNoCacheTile() {
        let app = AppInfo(
            url: URL(fileURLWithPath: "/Applications/Quokka.app"), bundleID: "test.quokka", name: "Quokka", version: "1", cacheBytes: 0,
            isProtected: true)
        #expect(model("quokka", apps: [app]).rows.map { $0.map(\.title) } == [["Quokka"]])
    }

    @Test func anUnmeasuredAppIsReported() {
        let app = AppInfo(url: URL(fileURLWithPath: "/Applications/Quokka.app"), bundleID: "test.quokka", name: "Quokka", version: "1")
        let model = model("quokka", apps: [app])
        #expect(model.unmeasured == app)
        var measured = app
        measured.cacheBytes = 214_000_000
        model.select("uninstall./Applications/Quokka.app")
        model.update(apps: [measured], groups: services.cleanup.groups)
        #expect(model.unmeasured == nil && model.rows.first?[1].title == "214 MB")
        #expect(model.selection?.title == "Hapus", "the selection stays when a size arrives")
    }

    /// Fails when a room adds a page nobody can search for.
    @Test func everyPageOfTheAppCanBeFound() {
        let known = Set((SearchCatalog.pages + SearchCatalog.settings).map { "\($0.room.rawValue).\($0.page ?? "main")" })
        for (room, pages) in RoomRegistry.standard.pages {
            for page in pages { #expect(known.contains("\(room.rawValue).\(page.id)"), "\(room) \(page.id)") }
        }
    }

    @Test(arguments: [
        ("riwayat", "page.battery.history"), ("history", "page.battery.history"), ("jadwal", "page.battery.schedule"),
        ("schedule", "page.battery.schedule"), ("low power", "page.battery.saver"), ("duplicates", "page.cleanup.duplicates"),
        ("kembar", "page.cleanup.duplicates"), ("firewall", "page.mac.protection"), ("leftovers", "page.apps.leftovers"),
        ("settings", "page.settings.main"), ("setelan", "page.settings.main"), ("cache", "junk.cache"), ("backup", "junk.phoneBackup"),
        ("mode gelap", "settings.appearance"), ("dark mode", "settings.appearance"), ("bahasa", "settings.language"),
    ]) func indonesianAndEnglishBothFindIt(query: String, id: String) {
        #expect(model(query).selected == id)
    }

    @Test func neverMoreThanTwoRowsOfThree() {
        for query in ["", "a", "e", "s", "i"] {
            let rows = model(query).rows
            #expect(rows.count <= 2 && rows.allSatisfy { (1...3).contains($0.count) }, "\(query)")
        }
    }

    @Test func arrowsWalkTheShelves() {
        let model = model()
        let all = model.rows.joined().map(\.id)
        #expect(all.count == 6 && model.selected == all[0])
        model.step(-1)
        #expect(model.selected == all[5])
        model.step(1)
        model.step(1)
        model.stepRow(1)
        #expect(model.selected == all[4])
        model.stepRow(1)
        #expect(model.selected == all[4])
        model.stepRow(-1)
        #expect(model.selected == all[1])
        model.query = "spo"
        #expect(model.selection?.title == "Spotify", "a new query selects its first result")
        model.query = "qwerty"
        model.step(1)
        #expect(model.rows.isEmpty && model.selection == nil)
    }

    @Test func openingGoesToThePageWithItsRequest() throws {
        let navigator = Navigator()
        navigator.isSearching = true
        let model = model("spo")
        let row = try #require(model.rows.first)
        model.open(row[0], with: navigator, apps: services.apps)
        #expect(navigator.room == .apps && navigator.page[.apps] == "installed" && navigator.request == "com.spotify.client")
        #expect(!navigator.isSearching && services.apps.requestedUninstall == nil)
        model.open(row[1], with: navigator, apps: services.apps)
        #expect(navigator.room == .cleanup && navigator.page[.cleanup] == "clean" && navigator.request == "junk.cache")
        model.open(row[2], with: navigator, apps: services.apps)
        #expect(navigator.room == .apps && services.apps.requestedUninstall?.lastPathComponent == "Spotify.app")
        #expect(services.apps.apps.value?.contains { $0.name == "Spotify" } == true, "nothing is deleted from search")
    }

    @Test func whatWasOpenedLastComesFirst() throws {
        let first = model("spo")
        let row = try #require(first.rows.first)
        first.open(row[0], with: Navigator(), apps: services.apps)
        first.open(row[2], with: Navigator(), apps: services.apps)
        let later = model()
        #expect(later.rows.first?.first?.title == "Spotify")
        #expect(later.rows.joined().contains { $0.title == "Hapus" } == false)
    }
}

@MainActor
struct SearchPageTests {
    /// "Setelan" means its front page, not the last inner page looked at.
    @Test func settingsOpenOnTheirFrontPage() {
        #expect(SearchCatalog.pages.first { $0.id == "page.settings.main" }?.page == "main")
    }
}
