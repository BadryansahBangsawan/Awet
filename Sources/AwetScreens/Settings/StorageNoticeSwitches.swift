import AwetCore
import Foundation

/// Which SSD and cooler notifications the user wants. All on until switched off; the master switch overrules them.
public struct StorageNoticeSwitches {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ kind: StorageNotice.Kind) -> String { "notices.\(kind.rawValue)" }

    public func isOn(_ kind: StorageNotice.Kind) -> Bool { defaults.object(forKey: key(kind)) as? Bool ?? true }
    public func set(_ kind: StorageNotice.Kind, _ on: Bool) { defaults.set(on, forKey: key(kind)) }

    /// The one switch for every notice of the cooler. A failed guard is told whatever it says.
    public var isCoolerOn: Bool { defaults.object(forKey: "notices.cooler") as? Bool ?? true }
    public func setCooler(_ on: Bool) { defaults.set(on, forKey: "notices.cooler") }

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
