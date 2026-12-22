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
        service.loginWorks = false
        await model.setOpensAtLogin(true, app: target)
        #expect(!model.opensAtLogin(target))
        #expect(model.message != nil)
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
