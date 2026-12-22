import AwetCore
import Observation
import ServiceManagement

public enum LoginState: Equatable, Sendable {
    case off, on
    /// Registered, but switched off in System Settings.
    case needsApproval
    /// Only an installed app can open at login.
    case unavailable
}

@MainActor
protocol LoginRegistering {
    var state: LoginState { get }
    func register() throws
    func unregister() throws
}

struct MainAppLogin: LoginRegistering {
    var state: LoginState {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered: .off
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// "Buka saat masuk". Off until the user turns it on.
@MainActor
@Observable
public final class LoginLaunch {
    public private(set) var state: LoginState
    /// Why the last change did not work, in words for the user.
    public private(set) var errorText: String?
    @ObservationIgnored private let login: any LoginRegistering

    init(login: (any LoginRegistering)? = nil) {
        let login = login ?? MainAppLogin()
        self.login = login
        state = login.state
    }

    public func refresh() {
        state = login.state
    }

    public func set(_ on: Bool) {
        errorText = nil
        do {
            try on ? login.register() : login.unregister()
        } catch {
            errorText = on
                ? t("Awet belum bisa dibuka otomatis. Taruh di folder Aplikasi, lalu coba lagi.")
                : t("Belum bisa dimatikan. Matikan lewat Pengaturan Sistem, bagian Item Login.")
        }
        state = login.state
        if errorText == nil, state == .needsApproval {
            errorText = t("Izinkan Awet di Pengaturan Sistem, bagian Item Login.")
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
