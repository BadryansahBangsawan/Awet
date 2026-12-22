import QuartzCore
import Testing
@testable import AwetIsland

final class FakeLens: CameraFeed, @unchecked Sendable {
    @MainActor let layer = CALayer()
    private(set) var isOn = true
    @MainActor private(set) var lose: () -> Void = {}
    nonisolated init() {}
    @MainActor func onLost(_ run: @escaping @MainActor () -> Void) { lose = run }
    func stop() { isOn = false }
}

final class FakeCamera: CameraSource, @unchecked Sendable {
    var answer = CameraAccess.granted
    var hasCamera = true
    var delay = Duration.zero
    private(set) var asked = 0
    private(set) var lenses: [FakeLens] = []
    func access() -> CameraAccess { answer }
    func ask() async -> CameraAccess {
        asked += 1
        return answer == .notAsked ? .granted : answer
    }
    func open() async -> (any CameraFeed)? {
        try? await Task.sleep(for: delay)
        guard hasCamera else { return nil }
        let made = FakeLens()
        lenses.append(made)
        return made
    }
}

@MainActor
struct CameraTests {
    private let source = FakeCamera()
    private let camera: CameraModel
    init() { camera = CameraModel(source: source) }

    @Test func theCameraIsOnOnlyWhileThePageIsOpen() async {
        camera.start()
        await until { camera.state == .running }
        #expect(source.lenses.map(\.isOn) == [true])
        camera.stop()
        #expect(source.lenses.map(\.isOn) == [false])
        #expect(camera.feed == nil && !camera.isListening)
    }

    @Test func aPageThatClosesWhileTheCameraStartsTurnsItOff() async {
        source.delay = .milliseconds(30)
        camera.start()
        await Task.yield()
        camera.stop()
        await until { source.lenses.count == 1 && !source.lenses[0].isOn }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(source.lenses.allSatisfy { !$0.isOn })
        #expect(camera.state == .off)
    }

    @Test func asksOnlyOnTheButton() async {
        source.answer = .notAsked
        camera.start()
        #expect(camera.state == .needsPermission && source.asked == 0 && source.lenses.isEmpty)
        camera.ask()
        await until { camera.state == .running }
        #expect(source.asked == 1)
        camera.stop()
    }

    @Test func deniedMissingAndUnpluggedAreSaid() async {
        source.answer = .denied
        camera.start()
        #expect(camera.state == .denied)
        camera.stop()
        (source.answer, source.hasCamera) = (.granted, false)
        camera.start()
        await until { camera.state == .failed }
        #expect(camera.state == .failed)
        source.hasCamera = true
        camera.run()
        await until { camera.state == .running }
        source.lenses[0].lose()
        #expect(camera.state == .failed && !source.lenses[0].isOn)
        camera.stop()
    }
}
