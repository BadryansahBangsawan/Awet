import AwetScreens
import Foundation
import Testing
@testable import AwetApp

@MainActor
private final class FakeMac {
    var steps: [String] = []
    var installed = true
    var helperError: String?
    var login = true
    var present: Set<String> = ["Library/Caches/com.awet.app", "Library/Application Support/Awet", "Library/Application Support/OtherApp"]
    var failing: String?
    var coolerIsGone = true
    let home = URL(fileURLWithPath: "/fake/home")

    private func name(_ url: URL) -> String { String(url.path.dropFirst(home.path.count + 1)) }

    var removal: AwetRemoval {
        AwetRemoval(
            helperIsInstalled: { self.installed },
            removeHelper: {
                self.steps.append("helper")
                if self.helperError == nil { self.installed = false }
                return self.helperError
            },
            opensAtLogin: { self.login },
            removeLoginItem: { self.steps.append("login") },
            stopCooler: { self.steps.append("cooler"); return self.coolerIsGone },
            resumeCooler: { self.steps.append("resume") },
            stopWork: { self.steps.append("stop") },
            home: home,
            app: URL(fileURLWithPath: "/fake/Awet.app"),
            exists: { self.present.contains(self.name($0)) },
            delete: {
                if self.failing == self.name($0) { throw CocoaError(.fileWriteNoPermission) }
                self.steps.append("delete \(self.name($0))")
            },
            trash: { self.steps.append("trash \($0.path)") },
            forgetSettings: { self.steps.append("settings") },
            resetPermissions: { self.steps.append("permissions") },
            quit: { self.steps.append("quit") })
    }
}

@MainActor
struct RemovalTests {
    @Test func removesInTheWrittenOrderAndLeavesOtherAppsAlone() async throws {
        let mac = FakeMac()
        try await mac.removal.run()
        #expect(mac.steps == [
            "helper", "login", "cooler", "stop", "delete Library/Caches/com.awet.app", "trash /fake/home/Library/Application Support/Awet",
            "settings", "permissions", "trash /fake/Awet.app", "quit",
        ])
    }

    @Test func aHelperThatStaysStopsEverythingElse() async {
        let mac = FakeMac()
        mac.helperError = "Dibatalkan."
        await #expect(throws: SettingsHookError.self) { try await mac.removal.run() }
        #expect(mac.steps == ["helper"])
    }

    @Test func aHelperAlreadyGoneIsNotAskedForAgain() async throws {
        let mac = FakeMac()
        mac.installed = false
        mac.login = false
        try await mac.removal.run()
        #expect(mac.steps.first == "cooler")
    }

    @Test func aCoolerOutOfReachIsToldOnceAndTheNextTryGoesOn() async throws {
        let mac = FakeMac()
        mac.coolerIsGone = false
        let removal = mac.removal
        let error = await #expect(throws: SettingsHookError.self) { try await removal.run() }
        #expect(error?.errorDescription == "Pendinginnya nggak kejangkau. Cabut dayanya, terus copot Awet lagi.")
        #expect(mac.steps == ["helper", "login", "cooler", "resume"])
        mac.steps = []
        try await removal.run()
        #expect(mac.steps.prefix(3) == ["login", "cooler", "stop"] && mac.steps.last == "quit")
    }

    @Test func aFileThatCannotGoKeepsTheApp() async {
        let mac = FakeMac()
        mac.failing = "Library/Caches/com.awet.app"
        await #expect(throws: SettingsHookError.self) { try await mac.removal.run() }
        #expect(!mac.steps.contains("trash /fake/Awet.app") && !mac.steps.contains("quit"))
    }
}

struct GuardEndTests {
    private func lockFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("awet-lock-\(UUID().uuidString)") }

    @Test func aGuardThatNeverRanIsGone() async {
        #expect(await GuardEnd.wait(lock: lockFile(), atMost: 0))
    }

    @Test func itWaitsForTheGuardToLetGoOfItsLock() async throws {
        let url = lockFile()
        let guardFile = open(url.path, O_CREAT | O_RDWR, 0o600)
        defer { close(guardFile); try? FileManager.default.removeItem(at: url) }
        #expect(flock(guardFile, LOCK_EX) == 0)
        let started = Date()
        // A thread of its own: the shared queues of a busy Mac may not come to it for seconds.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.3)
            flock(guardFile, LOCK_UN)
        }
        // Far more than it takes, so that only a lock that is never taken ends it.
        #expect(await GuardEnd.wait(lock: url, atMost: 60))
        #expect(Date().timeIntervalSince(started) >= 0.3)
    }

    /// The guard gave up long ago. Without this the removal would take the warning away and say nothing.
    @Test func aCoolerThatWasLeftOnIsNoGoodEnd() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let lock = folder.appendingPathComponent("cooler.lock"), mark = folder.appendingPathComponent("cooler.running")
        try Data().write(to: lock)
        #expect(await GuardEnd.wait(lock: lock, atMost: 5))
        try Data().write(to: mark)
        #expect(await GuardEnd.wait(lock: lock, atMost: 5) == false)
    }

    @Test func aGuardThatHangsIsNotWaitedForForever() async throws {
        let url = lockFile()
        let guardFile = open(url.path, O_CREAT | O_RDWR, 0o600)
        defer { close(guardFile); try? FileManager.default.removeItem(at: url) }
        #expect(flock(guardFile, LOCK_EX) == 0)
        #expect(await GuardEnd.wait(lock: url, atMost: 0.3) == false)
    }
}

struct UpdateRecordTests {
    @Test func saysCheckedOnlyAfterACheckFinished() {
        let record = UpdateRecord(defaults: MemoryDefaults())
        #expect(record.checkedAt == nil)
        let date = Date(timeIntervalSince1970: 1000)
        record.finished(found: "2.0.0", at: date)
        #expect(record.checkedAt == date)
        #expect(record.found(running: "1.0.0") == "2.0.0")
        #expect(record.found(running: "2.0.0") == nil)
        record.skip()
        #expect(record.found(running: "1.0.0") == nil)
    }
}
