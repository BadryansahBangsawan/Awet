import AwetCore
import AwetUI
import SwiftUI

/// Every state of the SSD page, for `Awet --snapshot`.
@MainActor
enum SSDSnapshots {
    static func register(in registry: RoomRegistry) {
        func add(
            _ name: String, request: String? = nil, size: CGSize = Metrics.windowSize,
            _ scene: DemoStorage.Scene = .healthy, _ change: @escaping @MainActor (DemoStorage) -> Void = { _ in }
        ) {
            registry.snapshot(name, room: .mac, page: "ssd", request: request, size: size) {
                let storage = DemoStorage(scene)
                change(storage)
                return Demo.services(storage: storage)
            }
        }
        // As drawn: a budget of 200 GB, two days over it.
        let drawn: @MainActor (DemoStorage) -> Void = { storage in
            storage.disks[0].dailyBudgetBytes = 200_000_000_000
            let written: [Int64] = [
                96, 142, 88, 210, 176, 64, 58, 120, 133, 190, 151, 71, 118, 84, 102, 160, 175, 92, 60, 55, 131, 144, 247, 186, 98, 77, 69,
                126, 140, 118,
            ]
            let first = storage.history.count - written.count
            for (i, gigabytes) in written.enumerated() where first + i >= 0 {
                storage.history[first + i].disks[StorageDisk.internalID] = gigabytes * 1_000_000_000
            }
        }
        // As drawn: Brave wrote what put the day over.
        let over: @MainActor (DemoStorage) -> Void = { storage in
            storage.disks[0].dailyBudgetBytes = 200_000_000_000
            storage.disks[0].writtenToday = 231_000_000_000
            if let i = storage.appsToday.firstIndex(where: { $0.bundleID == "com.brave.Browser" }) {
                storage.appsToday[i].bytes = 132_000_000_000
            }
        }
        add("ssd", .healthy, drawn)
        add("ssd-lewat", .budgetPassed, over)
        add("ssd-app", request: "ssd.app./Applications/Brave Browser.app", .budgetPassed, over)
        add("ssd-riwayat", request: "ssd.history", .healthy, drawn)
        add("ssd-riwayat-pertama", request: "ssd.history", .firstDay)
        add("ssd-riwayat-kosong", request: "ssd.history") { $0.history = [] }
        add("ssd-luar", request: "ssd.external")
        add("ssd-luar-dipakai", request: "ssd.external", .inUse)
        add("ssd-luar-macet", request: "ssd.external") {
            $0.ejection = Ejection(diskID: "demo-external", diskName: "SSD Kerja", state: .inUse([
                DiskHolder(id: "bin:node", name: "node"),
                DiskHolder(id: "/System/Applications/Preview.app", name: "Preview", bundleID: "com.apple.Preview", canQuit: true),
            ]))
        }
        add("ssd-luar-aman", request: "ssd.external") {
            $0.ejection = Ejection(diskID: "demo-external", diskName: "SSD Kerja", state: .ejected)
            $0.disks.removeLast()
        }
        add("ssd-luar-ditolak", request: "ssd.external") {
            $0.ejection = Ejection(
                diskID: "demo-external", diskName: "SSD Kerja", state: .refused("Disknya lagi dipakai macOS. Coba lagi sebentar."))
        }
        add("ssd-luar-banyak", request: "ssd.external") {
            var other = $0.disks[1]
            other.id = "demo-other"
            other.name = "Cadangan Foto Liburan Keluarga Besar 2019 sampai 2026"
            other.isMounted = false
            other.freeBytes = nil
            other.trim = .unknown
            $0.disks.append(other)
        }
        add("ssd-luar-lepas", request: "ssd.external") {
            $0.disks[1].name = "Cadangan Foto Liburan Keluarga Besar 2019 sampai 2026"
            $0.disks[1].isMounted = false
            $0.disks[1].freeBytes = nil
            $0.disks[1].trim = .no
        }
        add("ssd-luar-kosong", request: "ssd.external", .noExternal)
        add("ssd-belum-dibaca") {
            $0.hasRead = false
            $0.disks = []
        }
        add("ssd-mati") { $0.isOn = false }
        add("ssd-nggak-kebaca", .unreadable)
        add("ssd-aus", .worn)
        add("ssd-cadangan-tipis") {
            var health = SSDHealth(percentUsed: 12, sparePercent: 6)
            health.temperatureC = nil
            $0.disks[0].health = .known(health)
            $0.disks[0].freeBytes = 9_000_000_000
        }
        add("ssd-pertama", .firstDay)
        add("ssd-tanpa-luar", .noExternal)
        add("ssd-dibiarin") { $0.setIgnored("/Applications/Discord.app", true) }
        add("ssd-dibiarin-kartu", request: "ssd.ignored") {
            $0.setIgnored("/Applications/Discord.app", true)
            $0.setIgnored("bin:node", true)
        }
        add("ssd-perintah") { storage in
            storage.appsToday = [
                AppWrite(id: "bin:node", name: "node", bytes: 12_400_000_000),
                AppWrite(id: "bin:long", name: "gradle-worker-daemon-arm64", bytes: 8_100_000_000),
                storage.appsToday[0],
                AppWrite(id: AppWrite.systemID, name: "Sistem", bytes: 3_000_000_000),
            ]
        }
        add("ssd-besar", size: CGSize(width: 1280, height: 900), .healthy, drawn)
        add("ssd-riwayat-besar", request: "ssd.history", size: CGSize(width: 1280, height: 900))
        registry.snapshot("ssd-notifikasi", size: CGSize(width: 312, height: 490)) {
            AwetRoot { NoticeCard(preferences: Demo.services().preferences, showsCooler: true) {}.padding(18).background(Color.card) }
        }
    }
}
