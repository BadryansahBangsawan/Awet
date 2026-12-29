import AwetCore
import Foundation
import Testing
@testable import AwetMonitor

/// A Mac whose user answers as the test says. A second passes as soon as somebody waits for it.
@MainActor
private final class FakeMac {
    var given: Set<MacPermission> = []
    /// Given to a new process only.
    var fresh: Set<MacPermission> = []
    var answered: [MacPermission: PermissionState] = [:]
    var automation: [String: Automation.Access] = [Automation.systemEvents: .notAsked, Automation.finder: .notAsked]
    var running: Set<String> = []
    var says: Automation.Access = .granted
    /// What the user does after so many seconds.
    var after: (seconds: Int, run: () -> Void)?
    /// Does not answer the question of macOS.
    var ignores = false
    /// Time stands still, so a question stays open until it is skipped.
    var isFrozen = false
    /// The next reading of this permission waits for `letGo`.
    var holdsStateOf: MacPermission?
    /// A question of macOS stays open until `letGo`, like the real one until the user answers.
    var holdsQuestions = false
    private(set) var questions: [MacPermission] = [] { didSet { heard?() } }
    private(set) var settings: [MacPermission] = [] { didSet { heard?() } }
    private var held: CheckedContinuation<Void, Never>? { didSet { heard?() } }
    var isHolding: Bool { held != nil }
    private var heard: (() -> Void)?
    private(set) var automated: [String] = []
    private(set) var seconds = 0
    let asked = AskedPermissions(MemoryDefaults())

    private func hold() async { await withCheckedContinuation { held = $0 } }

    func letGo() {
        let waiting = held
        held = nil
        waiting?.resume()
    }

    /// Waits for what the service does next, however busy the Mac is. The limit only ends a test that would hang.
    func wait(_ what: String, until done: @escaping () -> Bool) async {
        guard !done() else { return }
        let (events, event) = AsyncStream<Void>.makeStream()
        heard = { if done() { event.finish() } }
        let limit = Task {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            Issue.record("Waited 30 s and it never happened: \(what)")
            event.finish()
        }
        for await _ in events {}
        limit.cancel()
        heard = nil
    }

    func service() -> LivePermissionService {
        LivePermissionService(mac: .init(
            state: { [self] in
                if holdsStateOf == $0 {
                    holdsStateOf = nil
                    await hold()
                }
                if given.contains($0) { return .granted }
                return [.disk, .accessibility, .screen].contains($0) ? nil : answered[$0] ?? .notAsked
            },
            freshlyAllowed: { [self] in fresh.contains($0) },
            question: { [self] permission in
                questions.append(permission)
                if holdsQuestions { await hold() }
                while ignores, !Task.isCancelled { await Task.yield() }
            },
            openSettings: { [self] in settings.append($0) },
            startSystemEvents: {},
            isRunning: { [self] in running.contains($0) },
            automation: { [self] id, asking in
                if asking {
                    automated.append(id)
                    if automation[id] != .denied { automation[id] = says }
                }
                return automation[id] ?? .notRunning
            },
            second: { [self] in
                while isFrozen, !Task.isCancelled { await Task.yield() }
                guard !Task.isCancelled else { return }
                seconds += 1
                if let after, seconds == after.seconds { after.run() }
                await Task.yield()
            },
            reopen: {}), asked: asked)
    }
}

@MainActor
struct PermissionTests {
    private let mac = FakeMac()

    @Test func readsEveryState() async {
        mac.given = [.accessibility, .camera]
        mac.answered[.calendar] = .denied
        mac.asked.insert(.disk)
        let service = mac.service()
        await service.refresh()
        #expect(service.states == [
            .accessibility: .granted, .camera: .granted, .calendar: .denied, .disk: .denied, .screen: .notAsked, .location: .notAsked,
            .notifications: .notAsked, .automation: .notAsked,
        ])
        #expect(!service.needsReopen)
    }

    @Test(arguments: [MacPermission.notifications, .calendar, .camera, .location])
    func aQuestionEndsWithItsAnswer(_ permission: MacPermission) async {
        mac.isFrozen = true
        mac.holdsQuestions = true
        let service = mac.service()
        mac.answered[permission] = .notAsked
        let ask = Task { await service.ask(permission) }
        await mac.wait("the question is open") { mac.isHolding }
        #expect(mac.questions == [permission] && service.asking == permission)
        mac.answered[permission] = .denied
        mac.letGo()
        await ask.value
        #expect(service.states[permission] == .denied && service.asking == nil && mac.settings.isEmpty)
    }

    @Test(arguments: [MacPermission.calendar, .camera, .location, .notifications])
    func aFormerNoLeadsToSystemSettings(_ permission: MacPermission) async {
        mac.answered[permission] = .denied
        mac.after = (3, { [mac] in mac.given.insert(permission) })
        let service = mac.service()
        await service.ask(permission)
        #expect(mac.questions.isEmpty && mac.settings == [permission] && mac.seconds == 3)
        #expect(service.states[permission] == .granted)
    }

    @Test(arguments: [MacPermission.accessibility, .screen])
    func theSecondTimeOpensTheListItself(_ permission: MacPermission) async {
        mac.after = (2, { [mac] in mac.given.insert(permission) })
        let service = mac.service()
        await service.ask(permission)
        #expect(mac.questions == [permission] && mac.settings.isEmpty && service.states[permission] == .granted)
        mac.given = []
        mac.after = nil
        await service.ask(permission)
        #expect(mac.questions == [permission] && mac.settings == [permission] && service.states[permission] == .denied)
    }

    @Test func diskOpensItsListAndGivesUpAfterThreeMinutes() async {
        let service = mac.service()
        await service.ask(.disk)
        #expect(mac.settings == [.disk] && mac.questions.isEmpty && mac.seconds == 180)
        #expect(service.states[.disk] == .denied && service.asking == nil)
    }

    @Test func anIgnoredQuestionEndsAfterThreeMinutes() async {
        mac.ignores = true
        let service = mac.service()
        await service.ask(.camera)
        #expect(mac.questions == [.camera] && mac.seconds == 180 && service.asking == nil)
    }

    @Test func skippingEndsTheWait() async {
        mac.isFrozen = true
        let service = mac.service()
        let ask = Task { await service.ask(.disk) }
        await mac.wait("System Settings opens") { mac.settings == [.disk] }
        #expect(service.asking == .disk)
        service.skip()
        await ask.value
        #expect(service.asking == nil && service.states[.disk] == .denied)
    }

    @Test func aSkipRightAfterTheClickCounts() async {
        // Held at its first reading, before it can go on to System Settings.
        mac.holdsStateOf = .disk
        let service = mac.service()
        let ask = Task { await service.ask(.disk) }
        await mac.wait("the first reading") { mac.isHolding }
        #expect(service.asking == .disk)
        service.skip()
        mac.letGo()
        await ask.value
        #expect(mac.settings.isEmpty && mac.seconds == 0)
    }

    @Test func aSecondAskTakesTheFirstOnesPlace() async {
        mac.isFrozen = true
        let service = mac.service()
        let first = Task { await service.ask(.disk) }
        await mac.wait("the first opens System Settings") { mac.settings == [.disk] }
        let again = Task { await service.ask(.disk) }
        await mac.wait("the second opens it again") { mac.settings.count == 2 }
        let other = Task { await service.ask(.accessibility) }
        await mac.wait("the question of the third") { mac.questions == [.accessibility] }
        await first.value
        await again.value
        #expect(service.asking == .accessibility)
        service.skip()
        await other.value
        #expect(mac.settings == [.disk, .disk])
    }

    @Test func whatIsGivenIsNotAskedAgain() async {
        mac.given = [.screen]
        await mac.service().ask(.screen)
        #expect(mac.questions.isEmpty && mac.settings.isEmpty && mac.seconds == 0)
    }

    @Test(arguments: [MacPermission.disk, .screen])
    func aYesOnlyANewProcessGetsNeedsAReopen(_ permission: MacPermission) async {
        mac.after = (2, { [mac] in mac.fresh = [permission] })
        let service = mac.service()
        await service.ask(permission)
        #expect(service.states[permission] == .granted && service.needsReopen && mac.seconds == 2)
        mac.given = [permission]
        await service.refresh()
        #expect(!service.needsReopen)
    }

    @Test func automationAsksForWhatRuns() async {
        mac.running = ["com.spotify.client", "com.apple.Safari", "com.example.other"]
        let service = mac.service()
        await service.ask(.automation)
        #expect(mac.automated == ["com.apple.systemevents", "com.apple.finder", "com.apple.Safari", "com.spotify.client"])
        #expect(service.states[.automation] == .granted)
    }

    @Test func aNoFromAMusicAppDoesNotCount() async {
        mac.automation = [Automation.systemEvents: .granted, Automation.finder: .granted, "com.spotify.client": .denied]
        let service = mac.service()
        await service.refresh()
        #expect(service.states[.automation] == .granted)
        mac.automation[Automation.finder] = .denied
        await service.refresh()
        #expect(service.states[.automation] == .denied)
    }

    @Test func onlyTheProofFileCountsAsDiskAccess() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Another protected file that happens to be readable says nothing.
        try Data([1]).write(to: folder.appendingPathComponent("CloudTabs.db"))
        let proof = folder.appendingPathComponent("TCC.db")
        #expect(FullDiskAccess.answer(proof: proof.path) == .unknown)
        try Data([1]).write(to: proof)
        #expect(FullDiskAccess.answer(proof: proof.path) == .given)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: proof.path)
        #expect(FullDiskAccess.answer(proof: proof.path) == .denied)
        #expect(FullDiskAccess.proof == "/Library/Application Support/com.apple.TCC/TCC.db")
    }

    @Test func startsAgainOnlyAfterTheOldCopyIsGone() async throws {
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["0.3"]
        try old.run()
        let mark = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: mark) }
        let shell = Reopening.waiting(for: old.processIdentifier, then: ["/usr/bin/touch", mark.path])
        try shell.run()
        #expect(!FileManager.default.fileExists(atPath: mark.path))
        await old.waitForEnd()
        await shell.waitForEnd()
        #expect(shell.terminationStatus == 0 && FileManager.default.fileExists(atPath: mark.path))
    }

    @Test func everyListHasItsAddress() {
        let addresses = Set(MacPermission.allCases.map { SystemSettingsDestination.permissionURL(for: $0).absoluteString })
        #expect(addresses.count == MacPermission.allCases.count)
        #expect(addresses.contains("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"))
    }
}
