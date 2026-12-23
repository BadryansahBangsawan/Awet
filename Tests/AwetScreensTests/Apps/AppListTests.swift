import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct AppListTests {
    private let service = FakeApps()
    private let model: AppsModel

    init() {
        let day = 86_400.0
        service.apps = .ready([
            app("beta", bytes: 300, opened: Date(timeIntervalSince1970: 3 * day)),
            app("Alpha", bytes: 200, opened: Date(timeIntervalSince1970: day)),
            app("gamma", bytes: 900, opened: Date(timeIntervalSince1970: 2 * day)),
        ])
        model = AppsModel(service: service)
    }

    private var names: [String] { model.visible.map(\.name) }

    @Test func sortsBySizeThenNameThenLongestUnused() {
        #expect(names == ["gamma", "beta", "Alpha"])
        model.cycleSort()
        #expect(names == ["Alpha", "beta", "gamma"])
        model.cycleSort()
        #expect(names == ["Alpha", "gamma", "beta"])
        model.cycleSort()
        #expect(model.sort == .size)
    }

    @Test func searchFiltersAndTheChosenAppFollows() {
        model.selectedID = model.visible[1].id
        model.query = " alp "
        #expect(names == ["Alpha"])
        #expect(model.selected?.name == "Alpha")
        model.query = "nothing"
        #expect(model.selected == nil)
    }

    @Test func arrowsStopAtBothEnds() {
        model.moveSelection(by: -1)
        #expect(model.selected?.name == "gamma")
        model.moveSelection(by: 2)
        model.moveSelection(by: 2)
        #expect(model.selected?.name == "Alpha")
    }

    @Test func finderRequestOpensTheUninstallScreenOfThatApp() async {
        service.requestedUninstall = URL(fileURLWithPath: "/fake/Applications/beta.app/")
        await model.takeRequest()
        #expect(model.uninstall?.app.name == "beta")
        #expect(service.requestedUninstall == nil)
    }

    @Test func finderRequestForAnUnknownAppSaysSo() async {
        service.requestedUninstall = URL(fileURLWithPath: "/fake/Applications/Ghost.app")
        await model.takeRequest()
        #expect(model.uninstall == nil)
        #expect(model.message?.contains("Ghost") == true)
    }

    @Test func finderRequestDuringARemovalIsAnsweredNotDropped() async {
        service.leftovers = [finding("app", .app, .surface)]
        model.openUninstall(model.visible[0])
        await model.uninstall?.load()
        service.gate.shut()
        let removal = Task { await model.uninstall?.remove() }
        while model.uninstall?.phase != .removing { await Task.yield() }
        service.requestedUninstall = URL(fileURLWithPath: "/fake/Applications/beta.app")
        await model.takeRequest()
        #expect(model.uninstall?.app.name == "gamma")
        #expect(model.message != nil)
        service.gate.open()
        await removal.value
    }

    @Test func aRunningRemovalCannotBeClosed() async {
        service.leftovers = [finding("app", .app, .surface)]
        model.openUninstall(model.visible[0])
        await model.uninstall?.load()
        service.gate.shut()
        let removal = Task { await model.uninstall?.remove() }
        while model.uninstall?.phase != .removing { await Task.yield() }
        model.closeUninstall()
        #expect(model.uninstall != nil)
        service.gate.open()
        await removal.value
        model.closeUninstall()
        #expect(model.uninstall == nil)
    }

    @Test func aCacheIsClearedOnceAndAFailureIsSaid() async throws {
        let target = try #require(model.selected)
        service.gate.shut()
        let first = Task { await model.clearCache(of: target) }
        while !model.busyCache.contains(target.id) { await Task.yield() }
        await model.clearCache(of: target)
        service.gate.open()
        await first.value
        #expect(service.calls.filter { $0.hasPrefix("cache") }.count == 1)
        #expect(model.clearedCache.contains(target.id))

        service.cacheResult = CleanResult(failures: [.init(path: "/fake", reason: "locked")])
        await model.clearCache(of: target)
        #expect(model.message?.contains("locked") == true)
    }

    @Test func aLoginChoiceThatFailsStaysAsItWas() async throws {
        let target = try #require(model.selected)
        for problem in [LoginItemChange.failed, .needsPermission, .onlyInSettings] {
            service.loginChange = problem
            await model.setOpensAtLogin(true, app: target)
            #expect(model.selected.map(model.opensAtLogin) == false)
            #expect(model.message != nil)
        }
        service.loginChange = .done
        await model.setOpensAtLogin(true, app: target)
        #expect(model.selected.map(model.opensAtLogin) == true && model.message == nil)
        // Switched off in System Settings since: the page follows.
        service.change(target) { $0.opensAtLogin = false }
        #expect(model.selected.map(model.opensAtLogin) == false)
    }

    @Test func aCacheThatCameBackIsNotCalledClean() async throws {
        let target = try #require(model.selected)
        await model.clearCache(of: target)
        #expect(model.selected.map(model.isCacheCleared) == true)
        service.change(target) { $0.cacheBytes = 5_000 }
        #expect(model.selected.map(model.isCacheCleared) == false)
    }

    @Test func aSecondVisitMeasuresNothingAgainUntilTheSizesAreOld() async {
        var time = Date(timeIntervalSince1970: 1_000_000)
        model.now = { time }
        service.apps = .ready([app("a", bytes: nil), app("b", bytes: nil), app("c", bytes: nil), app("d", bytes: nil)])
        service.sizes = ["a": 1, "b": 2, "c": 3, "d": 4]
        func measured() -> Int { service.calls.filter { $0.hasPrefix("measure") }.count }
        await model.load()
        #expect(measured() == 4)
        #expect(names == ["d", "c", "b", "a"])
        await model.load()
        #expect(measured() == 4)
        time.addTimeInterval(AppsModel.sizeLasts + 1)
        await model.load()
        #expect(measured() == 8)
    }

    @Test func theOrderWaitsForTheLastSize() async {
        service.apps = .ready([app("a", bytes: nil), app("b", bytes: nil), app("c", bytes: nil), app("d", bytes: nil), app("e", bytes: nil)])
        service.sizes = ["a": 1, "b": 2, "c": 3, "d": 4, "e": 5]
        let work = Task { await model.load() }
        var seen: Set<[String]> = []
        while service.calls.filter({ $0.hasPrefix("measure") }).count < 5 {
            if model.isMeasuring { seen.insert(names) }
            await Task.yield()
        }
        await work.value
        #expect(seen == [["a", "b", "c", "d", "e"]])
        #expect(names == ["e", "d", "c", "b", "a"])
    }

    @Test func sizesUnderTenGigabytesKeepTwoDecimals() {
        #expect(AppsText.size(1_840_000_000).value == Fmt.number(1.84, digits: 2))
        #expect(AppsText.size(12_300_000_000).value == Fmt.size(12_300_000_000).value)
        #expect(AppsText.size(443_000_000).unit == "MB")
    }

    @Test func soilPositionsMatchTheDesign() {
        let geometry = RootGeometry(size: CGSize(width: 684, height: 412))
        #expect((0..<3).map { geometry.x($0, of: 3) } == [130, 342, 554])
        #expect(RootLayer.allCases.map { geometry.layerY($0) } == [94, 200, 306])
    }
}
