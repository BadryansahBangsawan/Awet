import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct UninstallTests {
    private let service = FakeApps()

    private func planned(protected: Bool = false) async -> UninstallModel {
        service.leftovers = [
            finding("app", .app, .surface, bytes: 400),
            finding("cache", .cache, .surface, bytes: 100),
            finding("music", .userFiles, .surface, bytes: 900, ownership: .usersOwn),
            finding("shared", .shared, bytes: 50, ownership: .sharedWith(["Other"])),
            finding("maybe", .unclear, bytes: 5, ownership: .unclear),
            finding("job", .background, .root, bytes: 0, paths: 2),
            finding("permission", .permissions, .root, bytes: 0),
        ]
        let model = UninstallModel(app: app("Target", protected: protected), service: service)
        await model.load()
        return model
    }

    private func tile(_ kind: LeftoverKind, in model: UninstallModel) -> RootTile? {
        model.tiles.joined().first { $0.kind == kind }
    }

    @Test func onlyProvenFindingsStartTicked() async {
        let model = await planned()
        #expect(model.ticked == ["app", "cache", "job", "permission"])
        #expect(model.selectedBytes == 500)
    }

    @Test func tickingChangesWhatIsRemovedAndItsSize() async throws {
        let model = await planned()
        model.toggle(try #require(tile(.cache, in: model)))
        model.toggle(try #require(tile(.userFiles, in: model)))
        #expect(model.selectedBytes == 1300)
        await model.remove()
        #expect(service.calls == ["uninstall app,job,music,permission"])
        #expect(model.keptTiles.joined().map(\.kind).contains(.cache))
    }

    @Test func aBuiltInAppCannotBeRemoved() async {
        let model = await planned(protected: true)
        #expect(!model.canRemove)
        await model.remove()
        #expect(service.calls.isEmpty)
    }

    @Test func aSecondPressDoesNotRemoveTwice() async {
        let model = await planned()
        service.gate.shut()
        let first = Task { await model.remove() }
        while model.phase != .removing { await Task.yield() }
        await model.remove()
        service.gate.open()
        await first.value
        #expect(service.calls.count == 1)
    }

    @Test func aCleanRemovalHasNothingLeft() async {
        let model = await planned()
        await model.remove()
        #expect(model.outcome == .clean)
        #expect(model.remainingCount == 0)
        #expect(model.removedTheApp)
        #expect(model.pulledTileIDs.count == 4)
    }

    @Test func whatTheSecondScanFindsIsCountedAndKeepsItsRoot() async {
        let model = await planned()
        service.removal = { _ in
            UninstallResult(
                removed: [finding("app", .app, .surface)],
                remaining: [finding("job", .background, .root, paths: 2), finding("permission", .permissions, .root)])
        }
        await model.remove()
        #expect(model.outcome == .partial)
        #expect(model.remainingCount == 3)
        #expect(model.pulledTileIDs == Set([tile(.app, in: model)?.id].compactMap { $0 }))
    }

    @Test func nothingRemovedIsAFailure() async {
        let model = await planned()
        service.removal = { _ in
            UninstallResult(removed: [], remaining: [], failures: [.init(path: "/fake", reason: "no")])
        }
        await model.remove()
        #expect(model.outcome == .failed)
        #expect(!model.removedTheApp)
    }

    @Test func anExtensionThatStaysIsNamed() async {
        let model = await planned()
        service.removal = { _ in
            UninstallResult(
                removed: [finding("app", .app, .surface)], remaining: [finding("ext", .systemExtension, .root)])
        }
        await model.remove()
        #expect(model.activeExtensionLeft)
        #expect(model.remainingCount > 0)
    }

    @Test func puttingBackReadsThePlanAgain() async {
        let model = await planned()
        await model.remove()
        await model.putBack()
        #expect(model.phase == .choosing)
        #expect(!model.restoreFailed)
        #expect(model.changedDisk)
    }

    @Test func aHalfPutBackNamesWhatIsLeftAndTriesOnlyThatAgain() async {
        let model = await planned()
        let app = URL(fileURLWithPath: "/demo/A.app"), data = URL(fileURLWithPath: "/demo/data")
        let trash = URL(fileURLWithPath: "/demo/.Trash")
        service.removal = { _ in
            UninstallResult(removed: [finding("app", .app, .surface)], remaining: [], trashed: [app: trash, data: trash])
        }
        await model.remove()
        service.restoreLeaves = CleanResult(failures: [.init(path: data.path, reason: "sudah ada")], trashed: [data: trash])
        await model.putBack()
        #expect(model.restoreFailed)
        #expect(model.result?.failures.map(\.path) == [data.path])
        service.restoreLeaves = CleanResult()
        await model.putBack()
        #expect(service.restoreRequests.map { Set($0.keys) } == [[app, data], [data]])
        #expect(!model.restoreFailed)
        #expect(model.phase == .choosing)
    }
}
