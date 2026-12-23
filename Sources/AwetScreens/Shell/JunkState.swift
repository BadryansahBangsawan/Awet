import AwetCore
import AwetUI

/// What every summary says about the junk. Only a finished scan may say there is none.
enum JunkState: Equatable {
    case scanning
    case found(Int64)
    case needsAccess
    case unchecked
    case clean

    @MainActor
    init(_ cleanup: any CleanupService) {
        let bytes = cleanup.suggestedJunk.reduce(0) { $0 + $1.bytes }
        let searched = cleanup.groups.filter { !$0.kind.isPersonal }
        if cleanup.isScanning {
            self = .scanning
        } else if bytes > 0 {
            self = .found(bytes)
        } else if !cleanup.hasDiskAccess {
            self = .needsAccess
        } else if searched.contains(where: { $0.state == .scanning }) {
            self = .scanning
        } else if cleanup.lastScan == nil || searched.contains(where: { $0.state != .ready }) {
            self = .unchecked
        } else {
            self = .clean
        }
    }

    var words: String {
        switch self {
        case .scanning: t("Lagi nyari")
        case .found(let bytes): Fmt.bytes(bytes)
        case .needsAccess: t("Perlu izin")
        case .unchecked: t("Belum dicek")
        case .clean: t("Udah bersih")
        }
    }

    var icon: IconName {
        switch self {
        case .scanning, .unchecked: .search
        case .found: .brushCleaning
        case .needsAccess: .lock
        case .clean: .sparkles
        }
    }
}
