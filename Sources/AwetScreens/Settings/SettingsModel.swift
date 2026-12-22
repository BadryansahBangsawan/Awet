import AwetCore
import Foundation
import Observation

/// The actions of Setelan and its inner pages.
@MainActor
@Observable
final class SettingsModel {
    var notice: Notice?
    private(set) var opensAtLogin = false
    private(set) var isChangingHelper = false
    private(set) var isRemoving = false
    /// Awet cannot delete itself here; the rest is done and the user finishes in Finder.
    private(set) var finishInFinder = false
    private(set) var removedPath: String?

    func readLogin(_ hooks: any SettingsHooks) { opensAtLogin = hooks.opensAtLogin }

    func setLogin(_ on: Bool, _ hooks: any SettingsHooks) {
        do {
            try hooks.setOpensAtLogin(on)
            notice = nil
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
        opensAtLogin = hooks.opensAtLogin
    }

    // MARK: Excluded paths

    func exclude(_ urls: [URL], _ cleanup: any CleanupService, home: String = NSHomeDirectory()) {
        var known = Set(cleanup.excludedPaths.map { Self.full($0, home: home) })
        var repeated = false
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            if known.insert(path).inserted { cleanup.exclude(path) } else { repeated = true }
        }
        removedPath = nil
        notice = repeated ? Notice(text: t("Udah ada di daftar"), icon: .check) : nil
    }

    func include(_ path: String, _ cleanup: any CleanupService) {
        cleanup.include(path)
        removedPath = path
        notice = Notice(text: t("Dicek lagi pas kuras berikutnya"), icon: .undo2, button: t("Urungkan"))
    }

    func undoInclude(_ cleanup: any CleanupService) {
        guard let path = removedPath else { return }
        removedPath = nil
        notice = nil
        if !cleanup.excludedPaths.contains(path) { cleanup.exclude(path) }
    }

    static func full(_ path: String, home: String) -> String {
        let expanded = path == "~" || path.hasPrefix("~/") ? home + path.dropFirst() : path
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    static func short(_ path: String, home: String = NSHomeDirectory()) -> String {
        path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Battery helper

    func installHelper(_ battery: any BatteryService) async {
        await changeHelper(battery) { await battery.installHelper() }
    }

    func removeHelper(_ battery: any BatteryService) async {
        await changeHelper(battery) { await battery.removeHelper() }
    }

    private func changeHelper(_ battery: any BatteryService, _ change: () async -> Void) async {
        guard !isChangingHelper else { return }
        isChangingHelper = true
        defer { isChangingHelper = false }
        await change()
        notice = battery.lastError.map { Notice(text: $0) }
    }

    // MARK: Copot Awet

    /// Helper first, so charging is normal again even if a later step fails.
    func removeAwet(_ battery: any BatteryService, _ hooks: any SettingsHooks) async {
        guard !isRemoving else { return }
        isRemoving = true
        defer { isRemoving = false }
        notice = nil
        if battery.status?.phase != .helperMissing {
            await battery.removeHelper()
            if let error = battery.lastError {
                notice = Notice(text: error)
                return
            }
        }
        do {
            if hooks.opensAtLogin { try hooks.setOpensAtLogin(false) }
            if hooks.canRemoveAwet {
                try await hooks.removeAwet()
            } else {
                hooks.revealAwet()
                finishInFinder = true
            }
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
        opensAtLogin = hooks.opensAtLogin
    }
}

/// Words for the schedule, the language and the look.
enum SettingsText {
    /// 1 = Monday ... 7 = Sunday.
    static var shortDays: [String] { [t("Sen"), t("Sel"), t("Rab"), t("Kam"), t("Jum"), t("Sab"), t("Min")] }
    static var days: [String] { [t("Senin"), t("Selasa"), t("Rabu"), t("Kamis"), t("Jumat"), t("Sabtu"), t("Minggu")] }

    static func day(_ names: [String], _ weekday: Int) -> String { names[min(7, max(1, weekday)) - 1] }

    static func schedule(_ schedule: CleanSchedule) -> String {
        "\(day(shortDays, schedule.weekday)) \(Fmt.clock(minute: schedule.minute))"
    }

    /// Steps of half an hour that wrap around midnight and land on the half hour.
    static func stepped(_ minute: Int, by steps: Int) -> Int {
        let slot = steps > 0 ? minute / 30 + steps : (minute + 29) / 30 + steps
        return ((slot % 48) + 48) % 48 * 30
    }

    static func language(_ code: String?) -> String {
        switch code {
        case "id": "Indonesia"
        case "en": "English"
        default: t("Ikut Mac")
        }
    }

    static func appearance(_ appearance: Appearance) -> String {
        switch appearance {
        case .system: t("Ikut Mac")
        case .light: t("Terang")
        case .dark: t("Gelap")
        }
    }
}
