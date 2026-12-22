import AwetCore
import AwetUI
import SwiftUI

/// One external disk: what is known about it, and taking it off without damage.
struct SSDExternalView: View {
    let model: SSDModel
    let storage: any StorageService
    @Environment(\.roomSize) private var roomSize: CGSize

    private var externals: [StorageDisk] { storage.disks.filter { !$0.isInternal } }
    private var disk: StorageDisk? { externals.first { $0.id == model.diskID } }

    private var ejection: Ejection.State? {
        storage.ejection.flatMap { $0.diskID == model.diskID ? $0.state : nil }
    }

    var body: some View {
        Group {
            if ejection == .ejected {
                page(done)
            } else if let disk {
                page(present(disk))
            } else {
                gone
            }
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .roomHeader { header }
        // Opened before the first reading or before a disk was plugged in: take it when it arrives.
        .onChange(of: externals.first?.id, initial: true) {
            if model.diskID == nil, !externals.isEmpty { model.showExternal(storage) }
        }
    }

    private var header: some View {
        SSDHeader(title: t("SSD luar"), back: { model.back(storage) }) {
            if externals.count > 1 {
                ChoiceBar(
                    externals.prefix(3).map { .init($0.id, short($0.name), label: $0.name) },
                    selection: Binding(
                        get: { model.diskID ?? "" },
                        set: { id in if model.closing == nil { model.showExternal(storage, disk: id) } }))
            } else if disk?.health == .unreadableOverUSB {
                Text(t("Lewat USB")).font(.body13).foregroundStyle(Color.ink2)
            }
        }
    }

    private func short(_ name: String) -> String { name.count > 14 ? String(name.prefix(13)) + "…" : name }

    private func page<Right: View>(_ right: Right) -> some View {
        HStack(alignment: .top, spacing: 12) {
            tank.frame(width: 300, height: roomSize.height)
            VStack(spacing: 12) { right }
                .frame(width: roomSize.width - 312, alignment: .top)
        }
    }

    private var gone: some View {
        let known = !model.diskName.isEmpty
        return StateMessage(
            .hardDrive, level: 0, title: known ? t("%@ udah dicabut", model.diskName) : t("Belum ada SSD luar"),
            detail: known ? "" : t("Colok SSD luar, nanti muncul sendiri di sini."), button: t("Kembali"), icon: .chevronLeft
        ) { model.back(storage) }
    }

    // MARK: Tank

    private var tank: some View {
        let done = ejection == .ejected
        let shown = done ? nil : disk
        let used = shown.map { SSDFacts.usedPercent(total: $0.totalBytes, free: $0.freeBytes) } ?? 0
        let free = shown?.freeBytes.map(SSDFacts.size)
        let name = shown?.name ?? model.diskName
        let spoken: String =
            if done { t("Aman dicabut") }
            else if let free { t("%@ kosong", "\(free.value) \(free.unit)") }
            else { t("Nggak terpasang") }
        return Tank(
            level: done ? 0.5 : used, label: name, spoken: spoken,
            number: done ? nil : free.map { TankNumber($0.value, unit: t("%@ kosong", $0.unit), size: 64) },
            layers: used > 16 ? [TankLayer(id: "files", percent: used - 16, color: .sand2)] : [],
            water: shown?.isLowOnSpace == true ? .float : .water)
            .overlay(alignment: .top) {
                HStack(spacing: 8) {
                    Icon(.hardDrive, size: 20, color: .onTank)
                    Text(name).font(.awet(14)).foregroundStyle(Color.onTank).lineLimit(1).truncationMode(.middle)
                }
                .padding(.top, 16)
                .padding(.horizontal, 16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .overlay {
                if done {
                    Vessel(.checkCheck, size: 120, level: 100).offset(y: -2)
                } else if free == nil {
                    Text(t("Nggak terpasang")).font(.awet(17)).foregroundStyle(Color.onTank)
                }
            }
    }

    // MARK: Right side

    @ViewBuilder private var done: some View {
        Text(t("Aman dicabut")).font(.awet(28)).foregroundStyle(Color.ink)
            .frame(height: 262, alignment: .bottom)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
            .onAppear { AccessibilityNotification.Announcement(t("Aman dicabut")).post() }
        PillButton(t("Selesai"), icon: .check, width: .infinity, height: 52) { model.back(storage) }
    }

    @ViewBuilder private func present(_ disk: StorageDisk) -> some View {
        if let holders = model.closing ?? inUse {
            busy(holders, disk)
        } else if case .refused(let reason) = ejection {
            refused(reason)
        } else {
            facts(disk)
            sleepTile
            PillButton(t("Cabut SSD"), icon: .unplug, width: .infinity, height: 52, isBusy: ejection == .working) {
                Task { await model.eject(storage) }
            }
        }
    }

    private var inUse: [DiskHolder]? {
        if case .inUse(let holders) = ejection { return holders }
        return nil
    }

    private var tileWidth: CGFloat { ((roomSize.width - 312 - 24) / 3).rounded(.down) }

    private func facts(_ disk: StorageDisk) -> some View {
        let size = CGSize(width: tileWidth, height: 200)
        let object = CGSize(width: 88, height: 88)
        let health: (title: String, word: String, level: Double)
        if case .known(let value) = disk.health {
            let left = SSDFacts.lifeLeft(value)
            health = ("\(left)%", t("Umur tersisa"), Double(left))
        } else {
            health = (t("Kesehatan"), t("Nggak kebaca"), 0)
        }
        let trim: (title: String, level: Double, hint: String) =
            switch disk.trim {
            case .yes: (t("Jalan"), 88, t("macOS bersih-bersih blok kosong di SSD ini"))
            case .no: (t("Nggak jalan"), 0, t("macOS nggak bersih-bersih blok kosong di SSD ini"))
            default: (t("Belum ketahuan"), 0, t("Ketahuan beberapa menit setelah SSD dicolok, kalau macOS nyatet"))
            }
        let today = SSDFacts.text(disk.writtenToday)
        return HStack(spacing: 12) {
            ShelfTile(
                health.title, word: health.word, size: size, objectSize: object,
                hint: health.level == 0 ? t("macOS nggak bisa baca kesehatan SSD lewat USB") : ""
            ) {
                Vessel(.searchCheck, size: 88, level: health.level)
            }
            ShelfTile(trim.title, word: "TRIM", size: size, objectSize: object, label: "TRIM, \(trim.title)", hint: trim.hint) {
                Vessel(.sparkles, size: 88, level: trim.level)
            }
            ShelfTile(today, word: t("Hari ini"), size: size, objectSize: object, label: t("Ditulis hari ini %@", today)) {
                Vessel(.penLine, size: 88, level: min(100, Double(disk.writtenToday) / SSDFacts.gigabyte))
            }
        }
    }

    private var sleepTile: some View {
        ShelfTile(
            "", word: t("Lepas pas Mac tidur"), size: CGSize(width: roomSize.width - 312, height: 150),
            objectSize: CGSize(width: 66, height: 66), cornerAt: .tube, label: t("Lepas pas Mac tidur"),
            hint: t("Berlaku buat semua SSD luar. Yang lagi dipakai tetap terpasang.")
        ) {
            Vessel(.laptop, size: 66, level: storage.ejectBeforeSleep ? 84 : 0)
        } corner: {
            TubeSwitch(isOn: storage.ejectBeforeSleep, label: t("Lepas pas Mac tidur")) { storage.setEjectBeforeSleep($0) }
        }
    }

    @ViewBuilder private func busy(_ holders: [DiskHolder], _ disk: StorageDisk) -> some View {
        let quittable = holders.filter(\.canQuit).count
        let stuck = holders.filter { !$0.canQuit }.map(\.name)
        Text(holders.count == 1 ? t("Masih dipakai %@", holders[0].name) : t("Masih dipakai %@ app", "\(holders.count)"))
            .font(.awet(20)).lineLimit(1).foregroundStyle(Color.ink)
            .frame(height: 28)
            .accessibilityAddTraits(.isHeader)
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(holders) { holder in holderTile(holder) }
            }
            .frame(minWidth: roomSize.width - 312)
        }
        .scrollIndicators(holders.count > 3 ? .visible : .hidden)
        .frame(height: 172)
        if stuck.isEmpty {
            sleepTile
        } else {
            Text(t("Nggak bisa ditutup dari sini: %@. Tutup sendiri dulu ya.", stuck.joined(separator: ", ")))
                .font(.note).foregroundStyle(Color.ink2).multilineTextAlignment(.center).lineLimit(5)
                .frame(maxWidth: .infinity, minHeight: 150)
        }
        HStack(spacing: 10) {
            PillButton(t("Nanti aja"), look: .card, width: 120, height: 52) { model.later(storage) }
            if quittable == 0 {
                PillButton(t("Coba lagi"), icon: .rotateCcw, width: .infinity, height: 52, isBusy: ejection == .working) {
                    Task { await model.eject(storage) }
                }
            } else {
                PillButton(
                    closeTitle(holders, stuck: !stuck.isEmpty), icon: .x, width: .infinity, height: 52, isBusy: model.closing != nil
                ) { model.closeAndEject(holders, storage) }
            }
        }
    }

    private func closeTitle(_ holders: [DiskHolder], stuck: Bool) -> String {
        let closable = holders.filter(\.canQuit)
        if closable.count == 1 {
            return stuck ? t("Tutup %@, coba cabut", closable[0].name) : t("Tutup %@, lalu cabut", closable[0].name)
        }
        return stuck ? t("Tutup %@ app, coba cabut", "\(closable.count)") : t("Tutup %@ app, lalu cabut", "\(closable.count)")
    }

    private func holderTile(_ holder: DiskHolder) -> some View {
        ShelfTile(
            "", word: holder.name, size: CGSize(width: tileWidth, height: 172), objectSize: CGSize(width: 96, height: 96),
            label: holder.canQuit ? holder.name : t("%@, nggak bisa ditutup dari sini", holder.name)
        ) {
            if let bundleID = holder.bundleID {
                Jar(bundleID: bundleID, size: 96, level: 55)
            } else {
                Vessel(.codeXml, size: 92, level: 100, color: .float)
            }
        }
        .tip(holder.name)
    }

    @ViewBuilder private func refused(_ reason: String) -> some View {
        VStack(spacing: 10) {
            Vessel(.shieldAlert, size: 110, level: 20, color: .float)
            Text(t("Belum bisa dicabut")).font(.awet(20)).foregroundStyle(Color.ink)
            Text(reason).font(.note).foregroundStyle(Color.ink2).multilineTextAlignment(.center).lineLimit(5)
        }
        .frame(maxWidth: .infinity, minHeight: 362)
        .accessibilityElement(children: .combine)
        HStack(spacing: 10) {
            PillButton(t("Nanti aja"), look: .card, width: 120, height: 52) { model.later(storage) }
            PillButton(t("Coba lagi"), icon: .rotateCcw, width: .infinity, height: 52) { Task { await model.eject(storage) } }
        }
    }
}
