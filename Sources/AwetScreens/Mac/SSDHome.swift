import AwetCore
import AwetUI
import SwiftUI

/// The internal disk: two tanks, the four biggest writers, and five things on a shelf.
struct SSDHome: View {
    let model: SSDModel
    let storage: any StorageService
    @Environment(\.roomSize) private var roomSize: CGSize

    var body: some View {
        let upper = roomSize.height - 224
        let tank = ((roomSize.width - 244) / 2).rounded(.down)
        let disk = storage.disks.first(where: \.isInternal)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                lifeTank(disk).frame(width: tank, height: upper)
                writtenTank(disk).frame(width: tank, height: upper)
                writers(over: disk?.isOverBudget == true).frame(width: 220, height: upper, alignment: .top)
            }
            shelf(disk).frame(width: roomSize.width, height: 170)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) { ignoredButton }
    }

    private var health: SSDHealth? {
        if case .known(let value) = storage.disks.first(where: \.isInternal)?.health { return value }
        return nil
    }

    // MARK: Tanks

    private func lifeTank(_ disk: StorageDisk?) -> some View {
        let health = health
        let left = health.map(SSDFacts.lifeLeft)
        let spareLow = health.map(SSDFacts.isSpareLow) ?? false
        let warns = health.map { $0.isWorn || $0.criticalWarning } ?? false || spareLow
        let status: TankStatus =
            if health == nil { TankStatus(.circleHelp, t("Nggak kebaca")) }
            else if spareLow { TankStatus(.triangleAlert, t("Cadangan tipis")) }
            else if health?.criticalWarning == true { TankStatus(.triangleAlert, t("SSD ngasih peringatan")) }
            else if health?.isWorn == true { TankStatus(.triangleAlert, t("Umur tinggal dikit")) }
            else { TankStatus(.heartPulse, t("Umur tersisa")) }
        let spoken: String =
            left.map { t("%@%% tersisa", "\($0)") + (warns ? ", " + status.text : "") } ?? status.text
        return Tank(
            level: Double(left ?? 0), label: t("Umur SSD"), spoken: spoken,
            number: TankNumber(left.map { "\($0)" } ?? "–", unit: left == nil ? "" : "%", size: 76), status: [status],
            water: warns ? .float : .water)
    }

    private func writtenTank(_ disk: StorageDisk?) -> some View {
        let written = disk?.writtenToday ?? 0
        let budget = disk?.dailyBudgetBytes
        let scale = SSDFacts.tankScale(budget: budget, written: written)
        let shown = SSDFacts.size(written)
        let over = disk?.isOverBudget == true
        let spoken: String = budget.map {
            over ? t("%@, lewat jatah %@", SSDFacts.text(written), SSDFacts.text($0))
                : t("%@ dari jatah %@", SSDFacts.text(written), SSDFacts.text($0))
        } ?? SSDFacts.text(written)
        return Tank(
            level: min(96, Double(written) / SSDFacts.gigabyte / scale * 100), label: t("Ditulis hari ini"), spoken: spoken,
            number: TankNumber(shown.value, unit: shown.unit, size: over ? 56 : 62), status: [TankStatus(.penLine, t("Ditulis hari ini"))])
            .overlay {
                if let disk {
                    SSDBudgetFloat(budget: budget, scale: scale) { storage.setDailyBudget($0, disk: disk.id) }
                }
            }
    }

    // MARK: Writers

    @ViewBuilder private func writers(over: Bool) -> some View {
        let top = SSDFacts.topApps(storage.appsToday)
        if top.isEmpty {
            VStack(spacing: 10) {
                Vessel(.toples, size: 88, level: 0)
                Text(t("Belum ada app yang nulis hari ini")).font(.note).foregroundStyle(Color.ink2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            let largest = top.map(\.bytes).max() ?? 0
            VStack(spacing: 0) {
                ForEach([0, 2], id: \.self) { start in
                    HStack(spacing: 12) {
                        ForEach(start..<start + 2, id: \.self) { i in
                            if i < top.count {
                                writer(top[i], largest: largest, hot: over && i == 0 && !top[i].isSystem)
                            } else {
                                Color.clear.frame(width: 104, height: 150)
                            }
                        }
                    }
                }
            }
        }
    }

    private func writer(_ app: AppWrite, largest: Int64, hot: Bool) -> some View {
        let amount = SSDFacts.text(app.bytes)
        let name = app.isSystem ? t("Sistem") : app.name
        // A command line tool has the generic icon, which says nothing by itself.
        let isNameless = !app.isSystem && app.bundleID == nil && app.bundleURL == nil
        return ShelfTile(
            amount, word: isNameless ? name : "", size: CGSize(width: 104, height: 150), objectSize: CGSize(width: 76, height: 76),
            label: t("%@, sekitar %@ hari ini", name, amount),
            hint: app.isSystem ? t("Tulisan macOS sendiri") : "",
            action: app.isSystem ? nil : { model.openApp = app.id }
        ) {
            SSDWriterObject(app: app, size: 76, level: hot ? 88 : SSDFacts.jarLevel(app.bytes, largest: largest), hot: hot)
        }
    }

    // MARK: Shelf

    private func shelf(_ disk: StorageDisk?) -> some View {
        let width = ((roomSize.width - 48) / 5).rounded(.down)
        let size = CGSize(width: width, height: 170)
        let object = CGSize(width: 66, height: 66)
        let temperature = health?.temperatureC
        let share = storage.swapShare.map { ($0.share * 100).rounded() }
        let free = disk?.freeBytes
        let low = disk?.isLowOnSpace == true
        let externals = storage.disks.filter { !$0.isInternal }
        let external = externals.first
        let days = storage.history.count
        return HStack(alignment: .top, spacing: 12) {
            ShelfTile(
                temperature.map(Fmt.celsius) ?? "–", word: t("Suhu"), size: size, objectSize: object,
                hint: temperature == nil ? t("SSD ini nggak ngasih suhu") : t("Suhu SSD sekarang")
            ) {
                Vessel(.thermometer, size: 66, level: temperature ?? 0, color: (temperature ?? 0) > 70 ? .float : .water)
            }
            ShelfTile(
                share.map { "\(Fmt.number($0))%" } ?? "–", word: t("Karena memori"), size: size, objectSize: object,
                hint: t("Perkiraan bagian tulisan sejak Mac nyala yang gara-gara memori penuh")
            ) {
                Vessel(.memoryStick, size: 66, level: share ?? 0, color: .sand2)
            }
            ShelfTile(
                free.map(SSDFacts.text) ?? "–", word: low ? t("Kosong, tipis") : t("Kosong"), size: size, objectSize: object,
                hint: low ? t("Kosongin sampai minimal 10%% biar SSD awet") : (disk?.name ?? "")
            ) {
                Vessel(
                    .hardDrive, size: 66, level: SSDFacts.usedPercent(total: disk?.totalBytes ?? 0, free: free),
                    color: low ? .float : .sand2)
            }
            externalTile(external, count: externals.count, size: size, object: object)
            ShelfTile(
                SSDFacts.days(days), word: t("Riwayat"), size: size, objectSize: object,
                label: t("Riwayat tulis, %@", SSDFacts.days(days)), action: { model.showHistory() }
            ) {
                Vessel(.chartNoAxesColumn, size: 66, level: 60)
            }
        }
    }

    private func externalTile(_ disk: StorageDisk?, count: Int, size: CGSize, object: CGSize) -> some View {
        let value: String = disk.map { $0.freeBytes.map(SSDFacts.text) ?? t("Dilepas") } ?? "–"
        let word: String = count > 1 ? t("%@ SSD luar", "\(count)") : t("SSD luar")
        let label: String = disk.map { d in
            d.freeBytes.map { t("SSD luar %@, kosong %@", d.name, SSDFacts.text($0)) } ?? t("SSD luar %@, nggak terpasang", d.name)
        } ?? t("Nggak ada SSD luar")
        return ShelfTile(
            value, word: word, size: size, objectSize: object, label: label, hint: disk?.name ?? "",
            action: { model.showExternal(storage) }
        ) {
            Vessel(
                .hardDrive, size: 66,
                level: disk.map { SSDFacts.usedPercent(total: $0.totalBytes, free: $0.freeBytes) } ?? 0,
                color: disk?.isLowOnSpace == true ? .float : .water)
        } corner: {
            if disk != nil { Icon(.unplug, size: 18, color: .ink) }
        }
    }

    @ViewBuilder private var ignoredButton: some View {
        let count = storage.ignoredApps.count
        if count > 0 {
            PillButton(t("%@ app dibiarin", "\(count)"), look: .card, height: 30) { model.showsIgnored = true }
        }
    }
}

/// An app in its jar; the system is the Mac itself.
struct SSDWriterObject: View {
    let app: AppWrite
    let size: CGFloat
    let level: Double
    var hot = false

    var body: some View {
        if app.isSystem {
            Vessel(.laptop, size: size * 0.92, level: level, color: .sand2).frame(width: size, height: size)
        } else {
            Jar(bundleID: app.bundleID, url: app.bundleURL, size: size, level: level, color: hot ? .float : .water)
        }
    }
}
