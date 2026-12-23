import AppKit
import Testing
@testable import AwetIsland

final class FakeWatch: WatchSource, @unchecked Sendable {
    private let lock = NSLock()
    private var held = (stamp: Date?.some(Date(timeIntervalSince1970: 1)), ids: [Int32](), web: WebAnswer.up, asks: 0)
    private(set) weak var token: AnyObject?
    private(set) var event: (@Sendable () -> Void)?

    var stamp: Date? { get { lock.withLock { held.stamp } } set { lock.withLock { held.stamp = newValue } } }
    var ids: [Int32] { get { lock.withLock { held.ids } } set { lock.withLock { held.ids = newValue } } }
    var web: WebAnswer { get { lock.withLock { held.web } } set { lock.withLock { held.web = newValue } } }
    var asks: Int { lock.withLock { held.asks } }

    func stamp(_ folder: URL) async -> Date? { stamp }
    func processes(named name: String) async -> [Int32] { ids }
    func watch(_ folder: URL, _ changed: @escaping @Sendable () -> Void) -> AnyObject { listen(changed) }
    func watch(_ processes: [Int32], _ ended: @escaping @Sendable () -> Void) -> AnyObject { listen(ended) }
    func ask(_ page: URL) async -> WebAnswer {
        lock.withLock {
            held.asks += 1
            return held.web
        }
    }
    private func listen(_ run: @escaping @Sendable () -> Void) -> AnyObject {
        let made = NSObject()
        (token, event) = (made, run)
        return made
    }
}

@MainActor
struct WatchTests {
    private let source = FakeWatch()
    private let watch: WatchModel
    private let page: Watched.Target
    private let folder = Watched.Target.folder(URL(fileURLWithPath: "/demo/masuk"))
    @MainActor private final class Heard { var kinds: [WatchNews.Kind] = [] }
    private let heard = Heard()

    init() throws {
        page = .web(try #require(URL(string: "https://example.com/")))
        watch = WatchModel(source: source, saved: SavedFile(nil), pause: (.milliseconds(5), .milliseconds(5)))
        let heard = heard
        watch.onNews = { heard.kinds.append($0.kind) }
        watch.start()
    }
    private var state: WatchState? { watch.items.first.flatMap { watch.states[$0.id] } }

    @Test func aPageThatGoesDownAndComesBackIsNewsOnce() async {
        watch.add(page)
        await until { state == .up }
        source.web = .down
        await until { !heard.kinds.isEmpty }
        let asks = source.asks
        await until { source.asks > asks + 4 }
        #expect(heard.kinds == [.down])
        source.web = .up
        await until { heard.kinds.count == 2 }
        #expect(heard.kinds == [.down, .up])
        watch.stop()
        try? await Task.sleep(for: .milliseconds(20))
        let after = source.asks
        try? await Task.sleep(for: .milliseconds(40))
        #expect(source.asks == after)
    }

    @Test func noInternetIsNotAnOutage() async {
        watch.add(page)
        await until { state == .up }
        source.web = .offline
        await until { state == .offline }
        #expect(heard.kinds.isEmpty)
        watch.stop()
    }

    @Test func aFolderThatFillsUpIsOnePieceOfNews() async {
        watch.add(folder)
        await until { source.token != nil }
        #expect(state == .quiet)
        for i in 2...5 {
            source.stamp = Date(timeIntervalSince1970: Double(i))
            source.event?()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(heard.kinds == [.changed])
        source.stamp = nil
        source.event?()
        await until { state == .missing }
        #expect(state == .missing)
        watch.stop()
        #expect(source.token == nil)
    }

    @Test func whatHappenedWhileAwayIsToldOnReturn() async {
        source.ids = [42]
        watch.add(.process("ffmpeg"))
        await until { state == .running }
        watch.stop()
        #expect(source.token == nil)
        source.ids = []
        watch.start()
        await until { !heard.kinds.isEmpty }
        #expect(heard.kinds == [.ended])
        // And only once.
        watch.stop()
        watch.start()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(heard.kinds == [.ended])
        watch.stop()
    }

    @Test func aProcessThatNeverRanIsNoNews() async {
        watch.add(.process("tidak-ada"))
        await until { state == .missing }
        #expect(state == .missing && heard.kinds.isEmpty)
        watch.stop()
    }

    @Test func aProgramThatStartsIsNoticed() async {
        let launches = NotificationCenter()
        let model = WatchModel(source: source, saved: SavedFile(nil), launches: launches)
        model.start()
        model.add(.process("ffmpeg"))
        func now() -> WatchState? { model.states[model.items[0].id] }
        await until { now() == .missing }
        source.ids = [7]
        launches.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        await until { now() == .running }
        #expect(now() == .running)
        model.stop()
    }

    @Test func aCommandThatStartsIsSeenWhenThePageAppears() async {
        let island = testIsland([.watch], models: PageModels(watch: watch), live: false)
        watch.add(.process("ffmpeg"))
        await until { state == .missing }
        source.ids = [7]
        island.open(.page(.watch))
        await until { state == .running }
        #expect(state == .running)
        watch.stop()
    }

    @Test func aCommandThatStartsIsSeenWhenTheWatcherWakesAnyway() async {
        watch.add(.process("ffmpeg"))
        await until { state == .missing }
        watch.add(page)
        source.ids = [7]
        await until { state == .running }
        #expect(state == .running)
        watch.stop()
    }

    /// Folders made for this test.
    @Test func aFolderThatAppearsGoesAndComesBackIsFollowed() async throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        let wanted = place.appendingPathComponent("nanti/hasil", isDirectory: true)
        let model = WatchModel(source: MacWatch(), saved: SavedFile(nil))
        model.start()
        model.add(.folder(wanted))
        func now() -> WatchState? { model.states[model.items[0].id] }
        await until { now() == .missing }
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(now() == .missing)
        try FileManager.default.createDirectory(at: wanted, withIntermediateDirectories: false)
        await until { now() == .quiet }
        #expect(now() == .quiet)
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.removeItem(at: wanted)
        await until { now() == .missing }
        #expect(now() == .missing)
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.createDirectory(at: wanted, withIntermediateDirectories: false)
        await until { now() == .quiet }
        #expect(now() == .quiet)
        // The folder above goes too, and both come back.
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.removeItem(at: wanted.deletingLastPathComponent())
        await until { now() == .missing }
        try await Task.sleep(for: .milliseconds(200))
        try FileManager.default.createDirectory(at: wanted, withIntermediateDirectories: true)
        await until { now() == .quiet }
        #expect(now() == .quiet)
        model.stop()
    }

    @Test func removingStopsTheWatchAndTheListHasAnEnd() async {
        watch.add(folder)
        watch.add(folder)
        await until { source.token != nil }
        #expect(watch.items.count == 1)
        watch.remove(watch.items[0])
        #expect(source.token == nil && watch.items.isEmpty)
        for i in 0..<9 { watch.add(.process("p\(i)")) }
        #expect(watch.items.count == WatchModel.most)
        watch.stop()
    }

    /// A process and a folder made for this test.
    @Test func followsARealProcessAndARealFolder() async throws {
        let real = MacWatch()
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        let tool = place.appendingPathComponent("awet-uji")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: tool)
        // macOS sometimes kills a copied Apple tool for its signature, so the copy gets its own.
        let sign = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", tool.path])
        sign.waitUntilExit()
        let process = Process()
        process.executableURL = tool
        process.arguments = ["30"]
        try process.run()
        let model = WatchModel(source: real, saved: SavedFile(nil))
        let heard = heard
        model.onNews = { heard.kinds.append($0.kind) }
        model.start()
        model.add(.process("AWET-UJI"))
        await until { model.states[model.items[0].id] == .running }
        #expect(process.isRunning, "macOS let the copied tool run")
        #expect(model.states[model.items[0].id] == .running)
        try await Task.sleep(for: .milliseconds(50))
        process.terminate()
        await until { heard.kinds == [.ended] }
        #expect(heard.kinds == [.ended])
        model.add(.folder(place))
        await until { model.states[model.items[1].id] == .quiet }
        try await Task.sleep(for: .milliseconds(50))
        try Data().write(to: place.appendingPathComponent("baru"))
        await until { heard.kinds.count == 2 }
        #expect(heard.kinds == [.ended, .changed])
        model.stop()
    }

    @Test(arguments: [
        ("example.com", "https://example.com"), ("https://example.com/a?b=1", "https://example.com/a?b=1"), ("localhost:3000", "http://localhost:3000"),
        ("http://127.0.0.1:8080/x", "http://127.0.0.1:8080/x"),
    ])
    func readsAddresses(text: String, address: String) throws {
        #expect(WatchWords.read(text) == .target(.web(try #require(URL(string: address)))))
    }

    @Test func readsTheRest() {
        #expect(WatchWords.read(" ffmpeg ") == .target(.process("ffmpeg")))
        #expect(WatchWords.read("Google Chrome") == .target(.process("Google Chrome")))
        #expect(WatchWords.read("Safari.app") == .target(.process("Safari.app")))
        #expect(WatchWords.read("/demo/a/") == .target(.folder(URL(fileURLWithPath: "/demo/a", isDirectory: true))))
        #expect(WatchWords.read("http://example.com") == .needsHTTPS)
        #expect(WatchWords.read("file:///etc") == .nothing)
        #expect(WatchWords.read("  ") == .nothing)
    }
}
