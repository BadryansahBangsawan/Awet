import AppKit
import AwetCore
import Testing
@testable import AwetIsland

final class FakeCapture: CaptureSource, @unchecked Sendable {
    var may = true
    /// Allowed in System Settings after Awet started.
    var mayNow: Bool?
    var result = CaptureResult.taken
    private(set) var asked = 0
    private(set) var taken: [CaptureKind] = []
    private(set) weak var token: AnyObject?
    func mayRecord() -> Bool { may }
    func mayRecordNow() async -> Bool { mayNow ?? may }
    func askToRecord() { asked += 1 }
    func take(_ kind: CaptureKind) async -> CaptureResult {
        taken.append(kind)
        return result
    }
    func scan() async -> CaptureScan { .items([]) }
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        let made = NSObject()
        token = made
        return made
    }
}

@MainActor
struct CaptureTests {
    private let source = FakeCapture()

    private func island() -> IslandModel {
        var models = PageModels.fakes()
        models.capture = CaptureModel(source: source)
        let island = testIsland([.capture], models: models)
        island.aside = .zero
        island.open(.page(.capture))
        return island
    }

    @Test func stepsAsideAndComesBackWithThePicture() async {
        let island = island()
        island.take(.area)
        #expect(!island.stage.isOpen)
        #expect(source.token == nil)
        await until { island.stage.isOpen }
        #expect(island.stage == .open(.page(.capture)))
        #expect(source.taken == [.area])
    }

    @Test func escapeLeavesTheIslandClosed() async {
        source.result = .cancelled
        let island = island()
        island.take(.window)
        await until { source.taken.count == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!island.stage.isOpen)
    }

    @Test func aFailureIsSaidAndForgottenLater() async {
        source.result = .failed
        let island = island()
        island.take(.screen)
        await until { island.models.capture.hasFailed }
        #expect(island.stage.isOpen && island.models.capture.hasFailed)
        island.close()
        #expect(!island.models.capture.hasFailed)
    }

    @Test func withoutPermissionNothingIsTaken() async {
        source.may = false
        let island = island()
        #expect(source.asked == 0)
        island.take(.area)
        await until { source.asked == 1 }
        #expect(island.stage.isOpen && island.models.capture.needsPermission)
        #expect(source.asked == 1 && source.taken.isEmpty)
        source.may = true
        island.close()
        island.open(.page(.capture))
        await until { !island.models.capture.needsPermission }
        #expect(!island.models.capture.needsPermission)
    }

    @Test func aYesWhileAwetRunsCountsAtOnce() async {
        (source.may, source.mayNow) = (false, true)
        let island = island()
        island.take(.area)
        await until { island.stage.isOpen && !source.taken.isEmpty }
        #expect(source.taken == [.area] && source.asked == 0 && !island.models.capture.needsPermission)
    }

    @Test func followsTheFolderTheUserChooses() {
        final class Choice: @unchecked Sendable { var path: String? = "/a" }
        let choice = Choice()
        let capture = MacCapture(chosen: { choice.path })
        #expect(capture.folder?.path == "/a")
        choice.path = "~/b"
        #expect(capture.folder?.path == NSHomeDirectory() + "/b")
        choice.path = nil
        #expect(capture.folder?.lastPathComponent == "Desktop")
    }

    /// Only what macOS has marked as a screenshot is shown, newest first.
    @Test func findsScreenshotsAndNothingElse() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["foto keluarga.png", "tangkapan.png", "tangkapan.txt"] { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        for name in ["tangkapan.png", "tangkapan.txt"] {
            #expect(setxattr(folder.appendingPathComponent(name).path, "com.apple.metadata:kMDItemIsScreenCapture", "1", 1, 0, 0) == 0)
        }
        guard case .items(let items) = MacCapture.scan(folder) else { return #expect(Bool(false), "no items") }
        #expect(items.map(\.url.lastPathComponent) == ["tangkapan.png"])
        guard case .missing = MacCapture.scan(folder.appendingPathComponent("x")) else { return #expect(Bool(false), "not missing") }
    }

    @Test func filesLeaveAsACopyNeverAsAMove() {
        #expect(!FileDragView.allowed.contains(.move) && !FileDragView.allowed.contains(.delete))
        #expect(FileDragView.allowed.contains(.copy))
    }
}
