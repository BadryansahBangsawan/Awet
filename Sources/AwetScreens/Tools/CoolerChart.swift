import AwetCore
import AwetUI
import SwiftUI

/// The last hour: chip and plate, with the line of the lowest plate.
struct CoolerChart: View {
    let width: CGFloat
    let history: [CoolerSample]
    let lowest: Double

    static let height: CGFloat = 80

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.tank
            if CoolerFacts.hasChart(history), let end = history.last?.date {
                let start: Date = end.addingTimeInterval(-3600)
                area { $0.chipC.map { min(0.95, max(0, ($0 - 28) / 62)) } }.fill(Color.waterBack)
                area { $0.plateC.map { min(0.95, max(0.03, Double($0) / 150)) } }.fill(Color.water)
                Rectangle().fill(Color.float).frame(width: width, height: 1.5)
                    .offset(y: Self.height * (1 - min(0.95, max(0, lowest / 150))))
                ForEach(0..<3, id: \.self) { i in
                    Text(clock(start.addingTimeInterval(Double(i) * 1200)))
                        .font(.awet(12, .medium)).foregroundStyle(Color.onTank2)
                        .offset(x: 12 + CGFloat(i) * width / 3, y: 7)
                }
            } else {
                Text(t("Grafiknya muncul setelah ada beberapa bacaan"))
                    .font(.note).foregroundStyle(Color.onTank2)
                    .frame(width: width, height: Self.height)
            }
        }
        .frame(width: width, height: Self.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard CoolerFacts.hasChart(history) else { return t("Grafiknya muncul setelah ada beberapa bacaan") }
        let chip = history.compactMap(\.chipC).max()
        let plate = history.compactMap(\.plateC).min().map(Double.init)
        return t("Sejam terakhir: chip paling panas %@, pelat paling dingin %@", CoolerFacts.degrees(chip), CoolerFacts.degrees(plate))
    }

    private func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Fmt.clock(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// One filled shape per unbroken run of readings; a missing one leaves a gap.
    private func area(_ fraction: (CoolerSample) -> Double?) -> Path {
        guard let end = history.last?.date else { return Path() }
        var path = Path()
        var run: [CGPoint] = []
        func close() {
            if let first = run.first, let last = run.last {
                path.move(to: CGPoint(x: first.x, y: Self.height))
                run.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: last.x, y: Self.height))
                path.closeSubpath()
            }
            run = []
        }
        for sample in history {
            guard let part = fraction(sample) else {
                close()
                continue
            }
            let x = width * (1 - end.timeIntervalSince(sample.date) / 3600)
            run.append(CGPoint(x: x, y: Self.height * (1 - part)))
        }
        close()
        return path
    }
}
