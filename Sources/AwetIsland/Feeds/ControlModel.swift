import AppKit
import IOKit.pwr_mgt
import Observation

enum ControlProblem: Equatable, Sendable { case awakeRefused, screenRefused, appearanceDenied, appearanceFailed }

protocol ControlSource: Sendable {
    /// Keeps the Mac awake until the token is released. nil when macOS refuses.
    func keepAwake(for seconds: TimeInterval?) -> AnyObject?
    func turnScreenOff() async -> Bool
    func switchAppearance() async -> AppScript.Answer
}

/// Keeping the Mac awake is the one thing in the island that goes on after its page is closed.
@MainActor
@Observable
final class ControlModel {
    enum Length: CaseIterable, Sendable {
        case half, hour, open
        var seconds: TimeInterval? {
            switch self {
            case .half: 1800
            case .hour: 3600
            case .open: nil
            }
        }
    }

    private(set) var awake: Length?
    private(set) var ends: Date?
    private(set) var problem: ControlProblem?
    private(set) var isSwitching = false
    @ObservationIgnored private let source: any ControlSource
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var countdown: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date = Date.init

    init(source: any ControlSource = MacControls(), awake: Length? = nil, ends: Date? = nil, problem: ControlProblem? = nil) {
        self.source = source
        (self.awake, self.ends, self.problem) = (awake, ends, problem)
    }

    func left(at now: Date) -> TimeInterval { ends.map { max(0, $0.timeIntervalSince(now)) } ?? 0 }

    func share(at now: Date) -> Double {
        guard let awake else { return 0 }
        return awake.seconds.map { left(at: now) / $0 } ?? 1
    }

    /// The choice that is already on switches it off again.
    func press(_ length: Length) { awake == length ? sleepAgain() : keepAwake(length) }

    func keepAwake(_ length: Length) { keepAwake(length, for: length.seconds) }

    func keepAwake(_ length: Length, for seconds: TimeInterval?) {
        sleepAgain()
        problem = nil
        guard let made = source.keepAwake(for: seconds) else { return problem = .awakeRefused }
        (token, awake) = (made, length)
        guard let seconds else { return }
        ends = now().addingTimeInterval(seconds)
        countdown = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.sleepAgain() }
        }
    }

    func sleepAgain() {
        countdown?.cancel()
        (countdown, token, awake, ends) = (nil, nil, nil, nil)
    }

    func turnScreenOff() {
        problem = nil
        Task { [weak self, source] in
            if await !source.turnScreenOff() { self?.problem = .screenRefused }
        }
    }

    func switchAppearance() {
        guard !isSwitching else { return }
        (isSwitching, problem) = (true, nil)
        Task { [weak self, source] in
            let answer = await source.switchAppearance()
            guard let self else { return }
            self.isSwitching = false
            switch answer {
            case .ok: break
            case .denied: self.problem = .appearanceDenied
            case .failed: self.problem = .appearanceFailed
            }
        }
    }

    func forgetProblem() { problem = nil }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct MacControls: ControlSource {
    func keepAwake(for seconds: TimeInterval?) -> AnyObject? { AwakeToken(seconds: seconds) }

    func turnScreenOff() async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["displaysleepnow"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: false) }
                process.waitUntilExit()
                done.resume(returning: process.terminationStatus == 0)
            }
        }
    }

    /// The first time macOS asks for permission, so the answer may take a while.
    func switchAppearance() async -> AppScript.Answer {
        await AppScript.run(
            "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode", limit: 120)
    }
}

/// Two power assertions: one for the screen, one for the Mac itself when the screen is switched off by hand.
/// macOS ends them at the same time as the countdown, and when the app quits.
final class AwakeToken {
    private var ids: [IOPMAssertionID] = []

    init?(seconds: TimeInterval?) {
        for type in [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertPreventUserIdleSystemSleep] {
            var properties: [String: Any] = [
                kIOPMAssertionTypeKey: type, kIOPMAssertionNameKey: "Awet", kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
            ]
            if let seconds {
                properties[kIOPMAssertionTimeoutKey] = seconds
                properties[kIOPMAssertionTimeoutActionKey] = kIOPMAssertionTimeoutActionRelease
            }
            var id = IOPMAssertionID(0)
            guard IOPMAssertionCreateWithProperties(properties as CFDictionary, &id) == kIOReturnSuccess else { return nil }
            ids.append(id)
        }
    }
    deinit { ids.forEach { IOPMAssertionRelease($0) } }
}
