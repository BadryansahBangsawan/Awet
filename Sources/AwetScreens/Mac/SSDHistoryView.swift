import AwetCore
import AwetUI
import SwiftUI

/// Riwayat tulis: a bar of water per day, the days over budget in the float colour, and who wrote them.
struct SSDHistoryView: View {
    let model: SSDModel
    let storage: any StorageService
    @Environment(\.roomSize) private var roomSize: CGSize
    /// The day under the pointer or picked with the arrow keys.
    @State private var picked: Int?
    @FocusState private var focused: Bool

    var body: some View {
        let slots = SSDFacts.slots(storage.history, days: model.range)
        let height = 332 + max(0, roomSize.height - 524)
        let day: StorageDay? = picked.flatMap { $0 < slots.count ? slots[$0].day : nil }
        let apps = SSDFacts.topApps(day?.apps ?? SSDFacts.totals(slots.compactMap(\.day)), count: 4)
        let system = (day?.apps ?? SSDFacts.totals(slots.compactMap(\.day))).first(where: \.isSystem)
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                if slots.isEmpty { empty } else { chart(slots, height: height) }
                ChoiceBar(
                    [7, 30, 90].map { .init($0, "\($0)", label: t("%@ hari", "\($0)")) },
                    selection: Binding(get: { model.range }, set: { model.range = $0; picked = nil })
                )
                .padding(14)
            }
            .frame(width: roomSize.width, height: height)
            .background(Color.tank)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
            appRow(apps.filter { !$0.isSystem }, system: system)
        }
        .frame(width: roomSize.width, height: roomSize.height, alignment: .top)
        .roomHeader { SSDHeader(title: t("Riwayat tulis"), back: { model.back(storage) }) { EmptyView() } }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Vessel(.history, size: 93, level: 0)
            Text(t("Belum ada catatan")).font(.awet(17)).foregroundStyle(Color.onTank)
            Text(t("Muncul sendiri begitu Awet mulai mencatat")).font(.note).foregroundStyle(Color.onTank2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func written(_ day: StorageDay?) -> Int64 { day?.disks[StorageDisk.internalID] ?? 0 }

    private func chart(_ slots: [(date: Date, day: StorageDay?)], height: CGFloat) -> some View {
        let budget = storage.disks.first(where: \.isInternal)?.dailyBudgetBytes
        let largest = slots.map { written($0.day) }.max() ?? 0
        let top = max(Double(largest) * 1.13, Double(budget ?? 0) * 1.4, SSDFacts.gigabyte)
        let perByte = (height - 70) / top
        let count = slots.count
        let gap: CGFloat = count > 30 ? 2 : 5
        let width = (roomSize.width - 32 - CGFloat(count - 1) * gap) / CGFloat(count)
        let every = count <= 7 ? 1 : count / 6
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                for (i, slot) in slots.enumerated() {
                    let bytes = written(slot.day)
                    let x = 16 + CGFloat(i) * (width + gap)
                    if bytes > 0 {
                        let bar = max(3, CGFloat(bytes) * perByte)
                        var inside = context
                        inside.translateBy(x: x, y: size.height - 26 - bar)
                        inside.clip(to: Path(CGRect(x: 0, y: -3, width: width, height: bar + 3)))
                        let over = budget.map { bytes > $0 } ?? false
                        inside.opacity = picked == nil || picked == i ? 1 : 0.55
                        inside.fill(Self.bar(width: width, height: bar), with: .color(over ? .float : .water))
                    }
                    if (count - 1 - i) % every == 0 {
                        let number = Calendar.current.component(.day, from: slot.date)
                        context.draw(
                            Text("\(number)").font(.tab).foregroundStyle(picked == i ? Color.onTank : .onTank2),
                            at: CGPoint(x: x + width / 2, y: size.height - 13))
                    }
                }
                if let budget {
                    let y = size.height - 26 - CGFloat(budget) * perByte
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1.5)), with: .color(.float))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase {
                    picked = min(count - 1, max(0, Int((p.x - 16) / (width + gap))))
                } else {
                    picked = nil
                }
            }
            if let budget {
                Text(SSDFacts.text(budget))
                    .font(.awet(13, .bold)).foregroundStyle(Color.onWater).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: 66, height: 24)
                    .background(Color.float, in: Capsule(style: .circular))
                    .offset(x: roomSize.width - 78, y: height - 26 - CGFloat(budget) * perByte - 12)
                    .accessibilityLabel(t("Jatah tulis per hari %@", SSDFacts.text(budget)))
            }
            if let picked, picked < count {
                reading(spoken(slots[picked])).offset(x: roomSize.width - 254, y: 20)
            } else if storage.history.count == 1 {
                reading(t("Baru mulai dicatat hari ini")).offset(x: roomSize.width - 254, y: 20)
            }
        }
        .overlay { FocusRing(visible: focused, radius: Metrics.tankRadius) }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            step(press.key == .rightArrow ? 1 : -1, count: count)
            return .handled
        }
        .onChange(of: focused) { if !focused { picked = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Riwayat tulis"))
        .accessibilityValue(picked.map { $0 < count ? spoken(slots[$0]) : "" } ?? t("Paling banyak %@ sehari", SSDFacts.text(largest)))
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1, count: count) }
    }

    /// A column of water with two ripples on top.
    static func bar(width: CGFloat, height: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: height))
        for i in 0...12 {
            let q = Double(i) / 12
            path.addLine(to: CGPoint(x: width * q, y: -1.5 * sin(q * 4 * .pi)))
        }
        path.addLine(to: CGPoint(x: width, y: height))
        path.closeSubpath()
        return path
    }

    private func step(_ by: Int, count: Int) { picked = min(count - 1, max(0, (picked ?? count) + by)) }

    private func spoken(_ slot: (date: Date, day: StorageDay?)) -> String {
        let date = HistoryChart.day(slot.date, "EEE d MMM")
        return slot.day == nil ? t("%@, nggak ada catatan", date) : "\(date), \(SSDFacts.text(written(slot.day)))"
    }

    private func reading(_ text: String) -> some View {
        Text(text).font(.awet(12, .bold)).foregroundStyle(Color.onWater)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 20)
            .background(Color.onTank, in: Capsule(style: .circular))
            .frame(width: 242, alignment: .trailing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func appRow(_ apps: [AppWrite], system: AppWrite?) -> some View {
        let rows = Array(apps.prefix(4)) + (system.map { [$0] } ?? [])
        let width = ((roomSize.width - 48) / 5).rounded(.down)
        let largest = apps.map(\.bytes).max() ?? 0
        return HStack(alignment: .top, spacing: 12) {
            if rows.isEmpty {
                Text(t("Belum ada catatan app")).font(.note).foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity)
            }
            ForEach(rows) { app in
                let amount = SSDFacts.text(app.bytes)
                ShelfTile(
                    amount, word: app.isSystem ? "macOS" : "", size: CGSize(width: width, height: 160),
                    objectSize: CGSize(width: 72, height: 72), label: "\(app.isSystem ? "macOS" : app.name), \(amount)"
                ) {
                    SSDWriterObject(app: app, size: 72, level: app.isSystem ? 64 : SSDFacts.jarLevel(app.bytes, largest: largest))
                }
                .tip(app.isSystem ? "macOS" : app.name, amount)
            }
        }
        .frame(width: roomSize.width, height: 160, alignment: .topLeading)
    }
}
