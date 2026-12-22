import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct UpdatesTests {
    private let service = FakeApps()

    @Test func onlyWhatAwetCanInstallIsChosen() {
        service.updates = .ready([
            AppUpdate(app: app("one"), newVersion: "2", fromAppStore: false),
            AppUpdate(app: app("two"), newVersion: "2", fromAppStore: false, state: .failed("net")),
            AppUpdate(app: app("store"), newVersion: "2", fromAppStore: true),
            AppUpdate(app: app("off"), newVersion: "2", fromAppStore: false),
        ])
        let model = UpdatesModel(service: service)
        model.toggle(model.all[3])
        #expect(model.chosen == [app("one").id, app("two").id])
    }

    @Test func updatingCannotStartTwice() async {
        service.updates = .ready([AppUpdate(app: app("one"), newVersion: "2", fromAppStore: false)])
        let model = UpdatesModel(service: service)
        service.gate.shut()
        let first = Task { await model.updateChosen() }
        while !model.isUpdating { await Task.yield() }
        await model.updateChosen()
        await model.retry(model.all[0])
        service.gate.open()
        await first.value
        #expect(service.calls == ["update 1"])
    }
}

@MainActor
struct LeftoversTests {
    private let service = FakeApps()
    private let model: LeftoversModel

    init() {
        func group(_ id: String, _ bytes: Int64, suggested: Bool = true) -> OrphanGroup {
            OrphanGroup(id: id, name: id, leftovers: [finding(id, .cache, bytes: bytes)], suggested: suggested)
        }
        service.orphans = .ready([group("a", 300), group("b", 100), group("unsure", 50, suggested: false)])
        model = LeftoversModel(service: service)
    }

    @Test func theSuggestionIsTickedAndCanBeChanged() {
        #expect(model.chosenBytes == 400)
        model.toggle(model.all[2])
        model.toggle(model.all[0])
        #expect(model.chosen.map(\.id) == ["b", "unsure"])
        #expect(model.chosenBytes == 150)
    }

    @Test func whatFailedStaysOnScreen() async {
        service.removeResult = CleanResult(failures: [.init(path: "/fake/b/0", reason: "locked")])
        await model.removeChosen()
        #expect(model.all.map(\.id) == ["b", "unsure"])
        #expect(model.result?.failures.count == 1)
    }

    @Test func aFailureThatNamesNoKnownPathHidesNothing() async {
        service.removeResult = CleanResult(failures: [.init(path: "/elsewhere", reason: "locked")])
        await model.removeChosen()
        #expect(model.all.count == 3)
    }

    @Test func removingCannotStartTwice() async {
        service.gate.shut()
        let first = Task { await model.removeChosen() }
        while !model.isRemoving { await Task.yield() }
        await model.removeChosen()
        service.gate.open()
        await first.value
        #expect(service.calls == ["remove a,b"])
    }
}
