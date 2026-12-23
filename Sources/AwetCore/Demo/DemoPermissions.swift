import Observation

/// Says yes to everything unless told otherwise.
@MainActor @Observable
public final class DemoPermissions: PermissionService {
    public var states: [MacPermission: PermissionState]
    public private(set) var asking: MacPermission?
    public var needsReopen = false
    /// What the user answers.
    public var answers: [MacPermission: PermissionState] = [:]
    /// Wait until they are skipped.
    public var unanswered: Set<MacPermission> = []
    public private(set) var asked: [MacPermission] = []
    public private(set) var reopened = 0
    @ObservationIgnored private var leave: CheckedContinuation<Void, Never>?

    /// `state` for all of them, `except` for some.
    public init(_ state: PermissionState = .granted, except: [MacPermission: PermissionState] = [:]) {
        states = Dictionary(uniqueKeysWithValues: MacPermission.allCases.map { ($0, except[$0] ?? state) })
    }

    public func refresh() async {}
    public func ask(_ permission: MacPermission) async {
        skip()
        asked.append(permission)
        if unanswered.contains(permission) {
            asking = permission
            await withCheckedContinuation { leave = $0 }
        } else {
            states[permission] = answers[permission] ?? .granted
        }
    }
    public func skip() {
        asking = nil
        leave?.resume()
        leave = nil
    }
    public func reopen() { reopened += 1 }
}
