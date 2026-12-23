import AwetCore
import AwetUI
import SwiftUI

extension JunkKind {
    var title: String {
        switch self {
        case .cache: t("Cache")
        case .project: t("Proyek")
        case .developer: t("Developer")
        case .installer: t("Installer")
        case .aiTools: t("Alat AI")
        case .largeFiles: t("File besar")
        case .phoneBackup: t("iPhone")
        case .mail: t("Mail")
        }
    }

    var explanation: String {
        switch self {
        case .cache: t("Cache dan log yang dibikin ulang sendiri")
        case .project: t("Sisa build dan paket di folder proyek")
        case .developer: t("Cache alat developer")
        case .installer: t("File pemasang yang udah kepakai")
        case .aiTools: t("Cache alat AI")
        case .largeFiles: t("File besar dan lama punya kamu")
        case .phoneBackup: t("Cadangan iPhone di Mac ini")
        case .mail: t("Lampiran yang disimpan Mail")
        }
    }

    var vessel: VesselKind {
        switch self {
        case .cache: .fileStack
        case .project: .folderCode
        case .developer: .codeXml
        case .installer: .disc3
        case .aiTools: .bot
        case .largeFiles: .fileArchive
        case .phoneBackup: .smartphone
        case .mail: .mail
        }
    }

    var sand: Color {
        switch self {
        case .cache, .largeFiles, .phoneBackup, .mail: .sand1
        case .project: .sand2
        case .developer: .sand3
        case .installer: .sand4
        case .aiTools: .sand5
        }
    }
}

/// How full an object looks for a size. The points are read from the approved design.
enum FillLevel {
    private static let tiles: [(Double, Double)] = [
        (0, 0), (1.2, 11), (3.1, 18), (4.3, 24), (6.4, 30), (11.8, 42), (18.6, 56), (24.6, 70), (31.4, 86), (60, 96)]
    private static let items: [(Double, Double)] = [
        (0, 0), (1.8, 26), (2.3, 32), (3.8, 40), (4.9, 46), (7.4, 60), (11.2, 78), (20, 90), (50, 96)]
    private static let copies: [(Double, Double)] = [(0, 0), (0.4, 22), (2, 60), (3.1, 86), (5, 96)]

    static func tile(_ bytes: Int64) -> Double { read(tiles, bytes) }
    static func item(_ bytes: Int64) -> Double { read(items, bytes) }
    static func copy(_ bytes: Int64) -> Double { read(copies, bytes) }

    private static func read(_ points: [(Double, Double)], _ bytes: Int64) -> Double {
        guard bytes > 0 else { return 0 }
        let gb = Double(bytes) / 1e9
        guard let i = points.firstIndex(where: { $0.0 >= gb }) else { return points.last?.1 ?? 0 }
        guard i > 0 else { return 0 }
        let a = points[i - 1], b = points[i]
        // Something that exists never looks empty.
        return max(6, a.1 + (b.1 - a.1) * (gb - a.0) / (b.0 - a.0))
    }
}

extension DiskSpace {
    /// Share of the tank, 0...100.
    func percent(_ bytes: Int64) -> Double { totalBytes > 0 ? Double(bytes) / Double(totalBytes) * 100 : 0 }
    var usedPercent: Double { percent(totalBytes - freeBytes) }
}

extension Array where Element == JunkItem {
    var bytes: Int64 { reduce(0) { $0 + $1.bytes } }
    /// Only these fill or free the disk the tank shows.
    var onThisDisk: [JunkItem] { filter { !$0.isOnOtherDisk } }
}

extension JunkKind {
    var icon: IconName {
        switch self {
        case .cache: .fileStack
        case .project: .folderCode
        case .developer: .codeXml
        case .installer: .disc3
        case .aiTools: .bot
        case .largeFiles: .fileArchive
        case .phoneBackup: .smartphone
        case .mail: .mail
        }
    }
}
