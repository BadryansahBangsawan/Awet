import AppKit
import AwetCore
import ServiceManagement
import SwiftUI

/// What Setelan asks of the app itself, which no service in `AwetCore` offers.
@MainActor
public protocol SettingsHooks: AnyObject {
    var opensAtLogin: Bool { get }
    /// Throws `SettingsHookError` with words for the user.
    func setOpensAtLogin(_ on: Bool) throws
    /// False until the app can delete its own files.
    var canRemoveAwet: Bool { get }
    /// Deletes Awet.app, its preferences, history and caches, then quits. The helper and the login item are already gone.
    func removeAwet() async throws
    func revealAwet()
    /// The state of the whole app as text, without private data. Nil when the app offers none.
    func problemReport() async -> String?
}

extension SettingsHooks {
    public func problemReport() async -> String? { nil }
}

public struct SettingsHookError: LocalizedError, Sendable {
    public var errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

/// The login item through ServiceManagement. The app passes `remove` to make "Copot Awet" finish the job itself.
@MainActor
public final class SystemSettingsHooks: SettingsHooks {
    public static let shared = SystemSettingsHooks()
    private let remove: (@MainActor () async throws -> Void)?
    private let report: (@MainActor () async -> String)?

    public init(remove: (@MainActor () async throws -> Void)? = nil, report: (@MainActor () async -> String)? = nil) {
        self.remove = remove
        self.report = report
    }

    public func problemReport() async -> String? { await report?() }

    /// Only a real Awet.app can be a login item; a build run from a terminal never registers itself.
    private var isApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    public var opensAtLogin: Bool { isApp && SMAppService.mainApp.status == .enabled }

    public func setOpensAtLogin(_ on: Bool) throws {
        guard isApp else { throw SettingsHookError(t("Cuma bisa diatur dari Awet.app")) }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            throw SettingsHookError(t("Nggak bisa diubah. Atur di Setelan Mac, bagian Item Login."))
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            throw SettingsHookError(t("Izinkan Awet dulu di Item Login"))
        }
    }

    public var canRemoveAwet: Bool { remove != nil }
    public func removeAwet() async throws {
        guard let remove else { throw SettingsHookError(t("Buang Awet.app ke Tong Sampah lewat Finder")) }
        try await remove()
    }
    public func revealAwet() {
        if isApp { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
    }
}

private struct SettingsHooksKey: EnvironmentKey { static let defaultValue: (any SettingsHooks)? = nil }

extension EnvironmentValues {
    var settingsHooks: (any SettingsHooks)? {
        get { self[SettingsHooksKey.self] }
        set { self[SettingsHooksKey.self] = newValue }
    }
}

extension View {
    /// Replaces what Setelan asks of the app. Without this, `SystemSettingsHooks.shared` is used.
    public func settingsHooks(_ hooks: any SettingsHooks) -> some View { environment(\.settingsHooks, hooks) }
}
