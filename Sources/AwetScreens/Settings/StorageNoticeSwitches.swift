import AwetCore
import Foundation

/// Which SSD notifications the user wants. All on until switched off; the master switch overrules them.
public struct StorageNoticeSwitches {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ kind: StorageNotice.Kind) -> String { "notices.\(kind.rawValue)" }

    public func isOn(_ kind: StorageNotice.Kind) -> Bool { defaults.object(forKey: key(kind)) as? Bool ?? true }
    public func set(_ kind: StorageNotice.Kind, _ on: Bool) { defaults.set(on, forKey: key(kind)) }
    public func allows(_ kind: StorageNotice.Kind, master: Bool) -> Bool { master && isOn(kind) }

    static func title(_ kind: StorageNotice.Kind) -> String {
        switch kind {
        case .budget: t("Jatah tulis SSD lewat")
        case .unusualWriting: t("App banyak nulis")
        case .lowSpace: t("Ruang SSD tinggal dikit")
        case .keptMounted: t("SSD nggak dilepas pas tidur")
        case .remountFailed: t("SSD belum terpasang lagi")
        }
    }
}
