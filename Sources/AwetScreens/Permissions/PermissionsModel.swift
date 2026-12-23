import AwetCore
import Foundation
import Observation

/// Everything Awet may ask the user for: what macOS decides, and the helper that needs the administrator password.
enum PermissionItem: Hashable, Identifiable {
    case mac(MacPermission), battery

    /// Questions with a quick answer first, visits to System Settings after them, and disk last: it may need a reopen.
    static let order: [PermissionItem] = [
        .mac(.notifications), .mac(.calendar), .mac(.camera), .mac(.location), .mac(.automation), .battery, .mac(.accessibility),
        .mac(.screen), .mac(.disk),
    ]
    var id: String { if case .mac(let permission) = self { permission.rawValue } else { "battery" } }
}

extension AppServices {
    /// Without a battery that can be controlled there is nothing to install.
    var controlsBattery: Bool {
        guard let phase = battery.status?.phase else { return false }
        return phase != .unsupported
    }
    var permissionItems: [PermissionItem] { PermissionItem.order.filter { $0 != .battery || controlsBattery } }
    func isGiven(_ item: PermissionItem) -> Bool {
        switch item {
        case .mac(let permission): permissions.states[permission] == .granted
        case .battery: battery.isHelperInstalled
        }
    }
    var givenPermissions: Int { permissionItems.count(where: isGiven) }
}

/// The page with every permission, and the walk through all of them.
@MainActor
@Observable
final class PermissionsModel {
    @ObservationIgnored private let services: AppServices
    private(set) var isInstalling = false
    /// Why the helper is still missing, once the user tried.
    private var refusal: String?
    /// A new number ends the walk that carries the old one.
    @ObservationIgnored private var walk = 0

    init(services: AppServices) { self.services = services }

    var items: [PermissionItem] { services.permissionItems }
    var isComplete: Bool { items.allSatisfy(services.isGiven) }
    var needsReopen: Bool { services.permissions.needsReopen }
    var asking: PermissionItem? { isInstalling ? .battery : services.permissions.asking.map(PermissionItem.mac) }

    func state(_ item: PermissionItem) -> PermissionState {
        switch item {
        case .mac(let permission): services.permissions.states[permission] ?? .notAsked
        case .battery: services.isGiven(.battery) ? .granted : batteryProblem == nil ? .notAsked : .denied
        }
    }

    /// Words for the user when the helper cannot be there.
    var batteryProblem: String? {
        guard services.controlsBattery, !services.isGiven(.battery) else { return nil }
        if let refusal { return refusal }
        guard case .conflict(let apps) = services.battery.status?.phase else { return nil }
        return t("%@ juga ngatur ngecas. Tutup dulu, terus coba lagi.", apps.first ?? t("App lain"))
    }

    func refresh() async { await services.refreshPermissions() }

    /// One after another, each at most once. A no or a skip goes on to the next.
    func askAll() async {
        walk += 1
        let mine = walk
        for item in items where !services.isGiven(item) {
            await request(item)
            guard walk == mine else { return }
        }
    }

    /// Only this one, also when a walk was going on.
    func ask(_ item: PermissionItem) async {
        guard !services.isGiven(item) else { return }
        // A second click on the one that waits opens its list in System Settings; the walk goes on.
        if asking != item { walk += 1 }
        await request(item)
    }

    func skip() { services.permissions.skip() }
    func reopen() { services.permissions.reopen() }

    /// The page is gone: no further question may come up.
    func stop() {
        walk += 1
        skip()
    }

    private func request(_ item: PermissionItem) async {
        switch item {
        case .mac(let permission): await services.askPermission(permission)
        case .battery: await installHelper()
        }
    }

    private func installHelper() async {
        guard !isInstalling else { return }
        isInstalling = true
        await services.battery.installHelper()
        isInstalling = false
        refusal = services.battery.lastError ?? t("Izinnya belum jadi dikasih. Bisa dicoba lagi kapan aja.")
    }
}
