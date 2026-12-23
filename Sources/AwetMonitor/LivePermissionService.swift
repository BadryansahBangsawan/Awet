import AwetCore
import Foundation
import Observation

/// The permissions of this Mac: what macOS says now, and one question at a time.
@MainActor
@Observable
public final class LivePermissionService: PermissionService {
    public private(set) var states: [MacPermission: PermissionState] = [:]
    public private(set) var asking: MacPermission?
    public private(set) var needsReopen = false

    /// Everything that touches macOS.
    @MainActor
    struct Mac {
        /// The answer this copy of Awet gets. nil: it is not given, and macOS does not tell whether it ever asked.
        var state: @MainActor (MacPermission) async -> PermissionState?
        /// The answer a new process gets, for disk and screen.
        var freshlyAllowed: @MainActor (MacPermission) async -> Bool
        /// Shows the question of macOS. Returns with the answer, or at once when macOS gives none.
        var question: @MainActor (MacPermission) async -> Void
        var openSettings: @MainActor (MacPermission) -> Void
        var startSystemEvents: @MainActor () async -> Void
        var isRunning: @MainActor (_ bundleID: String) -> Bool
        var automation: @MainActor (_ bundleID: String, _ asking: Bool) async -> Automation.Access
        var second: @MainActor () async -> Void
        var reopen: @MainActor () -> Void
    }

    static let patience = 180
    /// Without these two, switches and cleaning do not work.
    static let automated = [Automation.systemEvents, Automation.finder]
    /// Asked for only while they run: macOS answers for nothing else.
    static let alsoAutomated = [
        "com.apple.Safari", "com.brave.Browser", "com.google.Chrome", "company.thebrowser.Browser", "com.spotify.client", "com.apple.Music",
    ]

    @ObservationIgnored private let mac: Mac
    @ObservationIgnored private let asked: AskedPermissions
    @ObservationIgnored private var current: Task<Void, Never>?
    @ObservationIgnored private var leave: (() -> Void)?
    /// The stream tells it a moment later, and by then System Settings could be open.
    @ObservationIgnored private var isSkipped = false
    /// Given by macOS, not yet to this copy.
    private var waitsForReopen: Set<MacPermission> = [] { didSet { needsReopen = !waitsForReopen.isEmpty } }

    public convenience init() { self.init(mac: .live()) }

    init(mac: Mac, asked: AskedPermissions = AskedPermissions()) { (self.mac, self.asked) = (mac, asked) }

    public func refresh() async {
        await withTaskGroup(of: Void.self) { group in
            // The one with an open question is read when it is answered.
            for permission in MacPermission.allCases where permission != asking {
                group.addTask { await self.look(permission) }
            }
        }
    }

    public func ask(_ permission: MacPermission) async {
        if asking == permission {
            mac.openSettings(permission)
            await current?.value
            return
        }
        while let running = current {
            skip()
            await running.value
        }
        // Before the task starts, so a skip can never come too early.
        let (ends, end) = AsyncStream<Void>.makeStream()
        (asking, leave, isSkipped) = (permission, { end.finish() }, false)
        let task = Task { await self.walk(permission, until: ends) }
        current = task
        await task.value
    }

    public func skip() {
        isSkipped = true
        leave?()
    }
    public func reopen() { mac.reopen() }

    // MARK: One question

    private func walk(_ permission: MacPermission, until ends: AsyncStream<Void>) async {
        let end = leave
        let work = Task {
            await self.look(permission)
            if self.states[permission] != .granted, !self.isSkipped { await self.request(permission) }
            end?()
        }
        for await _ in ends {}
        work.cancel()
        // A question of macOS cannot be taken back; its answer is read then or with the next refresh.
        await look(permission)
        (asking, leave, current) = (nil, nil, nil)
    }

    private func request(_ permission: MacPermission) async {
        let wasDenied = states[permission] == .denied
        // Marked first: Awet can be closed by macOS while the user answers.
        asked.insert(permission)
        if wasDenied || permission == .disk {
            mac.openSettings(permission)
        } else {
            switch permission {
            case .automation:
                await limited { await self.askAutomation() }
                return
            case .accessibility, .screen: await mac.question(permission)
            default:
                await limited { await self.mac.question(permission) }
                return
            }
        }
        for _ in 0..<Self.patience {
            await mac.second()
            guard !Task.isCancelled else { return }
            await look(permission)
            if states[permission] == .granted { return }
        }
    }

    /// An ignored question must not hold up the rest forever.
    private func limited(_ question: @escaping @MainActor () async -> Void) async {
        let (ends, end) = AsyncStream<Void>.makeStream()
        let answer = Task {
            await question()
            end.finish()
        }
        let clock = Task {
            for _ in 0..<Self.patience where !Task.isCancelled { await mac.second() }
            end.finish()
        }
        for await _ in ends {}
        answer.cancel()
        clock.cancel()
    }

    private func askAutomation() async {
        await mac.startSystemEvents()
        for id in Self.automated + Self.alsoAutomated.filter(mac.isRunning) {
            guard !Task.isCancelled else { return }
            _ = await mac.automation(id, true)
        }
    }

    // MARK: Reading

    private func look(_ permission: MacPermission) async {
        if permission == .automation {
            set(permission, await automationState())
            return
        }
        if let state = await mac.state(permission) {
            waitsForReopen.remove(permission)
            set(permission, state)
        } else if permission == .disk || permission == .screen, await mac.freshlyAllowed(permission) {
            waitsForReopen.insert(permission)
            set(permission, .granted)
        } else {
            waitsForReopen.remove(permission)
            set(permission, asked.contains(permission) ? .denied : .notAsked)
        }
    }

    private func set(_ permission: MacPermission, _ state: PermissionState) {
        if states[permission] != state { states[permission] = state }
    }

    /// One that was never asked comes first: a question is quicker than System Settings.
    private func automationState() async -> PermissionState {
        await mac.startSystemEvents()
        var answers: [Automation.Access] = []
        for id in Self.automated { answers.append(await mac.automation(id, false)) }
        if answers.allSatisfy({ $0 == .granted }) { return .granted }
        return answers.contains(.notAsked) || answers.contains(.notRunning) ? .notAsked : .denied
    }
}
